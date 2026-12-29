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

## The good's turns left and the stock they run on (`ProductionModel.turns_left` / `row_stock`).
const GOOD_TURNS := "turns"
const GOOD_STOCK := "stock"
## A good's flow entry (`ProductionModel.flows`), beside `TOTAL` (all made) and `PLACES`.
const MADE := "made"
const USED := "used"
const USED_TOTAL := "used_total"

# ---- how long a good lasts --------------------------------------------------------------------------
## The `stock_warning` levers the sim publishes, in turns of run-out.
const WARNING_DANGER_KEY := "danger_turns"
const WARNING_WARN_KEY := "warn_turns"
const WARNING_RING_KEY := "ring_turns"
const TONE_DANGER := &"danger"
const TONE_WARN := &"warn"
const TONE_QUIET := &"quiet"
## Slack so a figure like 2.9999999 reads as 3, and the stock below which there is none.
const TURNS_EPSILON := 0.001
const STOCK_EPSILON := 0.001
## A net flow this close to zero is not falling, so bands that balance do not read as a runout from float
## dust. Matches the sim's `NO_FLOW` (`core_sim/src/logistics.rs`), which its own runout uses.
const NO_FLOW := 0.000001
## Above this the figure is not worth telling apart.
const LASTS_CAP_TURNS := 50
const LASTS_MANY_FORMAT := "Lasts %d turns"
const LASTS_ONE := "Lasts 1 turn"
const LASTS_CAPPED_FORMAT := "Lasts %d+ turns"
const LASTS_THIS_TURN := "Runs out this turn"
const LASTS_OUT := "Out"
const LASTS_META := "production_lasts"

# ---- made and used, by source ------------------------------------------------------------------------
const MADE_LABEL := "Made"
const USED_LABEL := "Used"
## The wire's source words, in the order a bar and its source line list them, and what the player reads.
## `weather` (#1077) is what spare goods lose in the open; it is the last `used` source, never a `made` one.
const FLOW_SOURCES: Array[String] = ["work", "bench", "upkeep", "roads", "builds", "fighting", "weather"]
const FLOW_SOURCE_NAMES := {"work": "Work", "bench": "Benches", "upkeep": "Upkeep", "roads": "Roads",
	"builds": "Builds", "fighting": "Fighting", "weather": "Left in the open"}
const FLOW_TIP_FORMAT := "%s: %s"
const FLOW_LABEL_WIDTH := 48.0
const FLOW_TOTAL_WIDTH := 48.0
const FLOW_BAR_HEIGHT := 16.0
const FLOW_BAR_MIN_WIDTH := 60.0
## The gap between two segments, and the least a segment is drawn at.
const FLOW_SEGMENT_GAP := 2.0
const FLOW_SEGMENT_MIN_WIDTH := 1.0
## The line under a bar: its first word, a source's swatch and `name amount`, and the space between sources.
const FLOW_SOURCE_LEADS := {MADE: "from", USED: "by"}
const FLOW_SOURCE_FORMAT := "%s %s"
const FLOW_SWATCH := 9.0
const FLOW_SOURCE_GAP := 12
## On a bar segment (its source), on a bar and on a row's total (`made` / `used`), on a source line (its side)
## and on each entry of one (its source).
const FLOW_SEGMENT_META := "production_flow_segment"
const FLOW_BAR_META := "production_flow_bar"
const FLOW_TOTAL_META := "production_flow_total"
const FLOW_SOURCE_LINE_META := "production_flow_source_line"
const FLOW_SOURCE_META := "production_flow_source"

# ---- the goods tile's ring and badge ----------------------------------------------------------------
## The box every goods tile's art stands in; the ring is drawn round its edge, so the art is smaller than it.
const GOODS_RING_BOX := 44.0
const GOODS_RING_WIDTH := 3.0
const GOODS_RING_SEGMENTS := 48
## The least of the circle the ring draws, so a good that is out still shows its tint.
const GOODS_RING_MIN_FRACTION := 0.03
const GOODS_RING_TRACK_ALPHA := 0.35
const BADGE_SIZE := 16.0
const BADGE_FONT_SIZE := 11
const BADGE_PAD_H := 3
const BADGE_EDGE_WIDTH := 1
## On a goods tile: its good's key.
const GOODS_TILE_META := "production_goods_tile"
const RING_META := "production_goods_ring"
const BADGE_META := "production_goods_badge"

## ---- the bar's running-out stepper ----
const RUNNING_OUT_FORMAT := "⚠ %d running out"
const RUNNING_OUT_STEP_FORMAT := "⚠ %d of %d running out"
const RUNNING_OUT_PREV_TOOLTIP := "Previous good running out"
const RUNNING_OUT_NEXT_TOOLTIP := "Next good running out"
## No good of the list is open.
const NO_POSITION := -1
## Frames until a re-rendered goods column has been fitted and laid out, so a tile can be scrolled to.
const REVEAL_FRAMES := 2

## A source's colour, the same in both bars. None is the danger or warn tint.
static func flow_color(source: String) -> Color:
	match source:
		"work":
			return HudStyle.HEALTHY
		"bench":
			return HudStyle.SIGNAL
		"upkeep":
			return HudStyle.SIGNAL_DEEP
		"roads":
			return HudStyle.VOICE_INK
		"builds":
			return HudStyle.READY
		"weather":
			return HudStyle.WARN
		_:
			return HudStyle.BELIEF

static func tone_color(tone: StringName) -> Color:
	match tone:
		TONE_DANGER:
			return HudStyle.DANGER
		TONE_WARN:
			return HudStyle.WARN
		_:
			return HudStyle.INK_DIM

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
## The whole scope reads "<Name> faction" once the sim has published the player faction's name, else this.
const SCOPE_WHOLE_FORMAT := "%s faction"
const SCOPE_WHOLE_FALLBACK := "Entire faction"
const SCOPE_TOOLTIP := "Whose production"
const SCOPE_PREV_GLYPH := "◀"
const SCOPE_NEXT_GLYPH := "▶"
const SCOPE_PREV_TOOLTIP := "Previous"
const SCOPE_NEXT_TOOLTIP := "Next"
const BENCHES_ONE := "%d bench"
const BENCHES_MANY := "%d benches"
const CRAFTERS_ONE := "%d crafter"
const CRAFTERS_MANY := "%d crafters"
## The marks those two counts wear in place of the noun (`ProductionWidgets.count_mark`); the words are the hover.
const BENCH_MARK := "bench"
const CRAFTER_MARK := "crafter"
## The marks `ProductionWidgets.icon_for` hands the larder (`provisions`) and fodder: the HUD's food mark, and the crop-role art.
const FOOD_MARK := "food"
const FODDER_CROP_ROLE := "fodder"
## A material named for the plant it comes from wears that species' art (`materials.json` `grape` <- `flora_config.json` `grapevine`).
const GOOD_FLORA_SPECIES := {"grape": "grapevine"}
const COUNT_MARK_SIZE := 26.0
const COUNT_MARK_SMALL_SIZE := 20.0
const COUNT_MARK_GAP := 4
const COUNT_MARK_META := "production_count_mark"
const CLOSE_GLYPH := "✕"
const CLOSE_TOOLTIP := "Close production"

## `+1.5` a turn on a tile, and the held figure's trimmed format.
const PER_TURN_FORMAT := "+%s"
const PER_TURN_LONG_FORMAT := "+%s a turn"
const AMOUNT_DECIMALS := 1
## An amount that would round to nothing at one decimal is given this many, and under the last of those reads as less than it.
const AMOUNT_FINE_DECIMALS := 2
const AMOUNT_LEAST_TEXT := "<0.01"
const HELD_ZERO := "0"

## A recipe line's owned-at-this-tier figure in the Make picker.
const OWNED_FORMAT := "have %s"
const SECTION_HELD := "Held"
const SECTION_BENCHES := "Who's making it"
## The Stock tab's section headings.
const SECTION_EACH_TURN := "Each turn"
const SECTION_QUALITY := "Quality"
const SECTION_USED_FOR := "Used for"
const USED_FOR_META := "production_used_for"
## The Quality table: its column heads, the cell for a reading a lot does not have, and the space between columns.
const QUALITY_AMOUNT := "Amount"
const QUALITY_COUNT := "Count"
const QUALITY_GRADE := "Grade"
const QUALITY_NONE := "–"
const QUALITY_COLUMN_GAP := 28
const QUALITY_TABLE_META := "production_quality_table"
const QUALITY_HEAD_META := "production_quality_head"
const QUALITY_CELL_META := "production_quality_cell"
## The good page's tabs, its one-line lines and its footer.
const GOOD_TAB_NAMES := {"make": "Make", "stock": "Stock", "who": SECTION_BENCHES}
## Their icons.
const GOOD_TAB_MARKS := {"make": "crafter", "stock": "storage_pit", "who": "workers"}
const NOBODY_MAKING := "No band is making this."
const COST_HELD_FORMAT := "%s: %s held, %s needed"
const FOOTER_MAKE_HEIGHT := 40.0
const FOOTER_MAKE_META := "production_footer_make"
const HELD_LINE_META := "production_held_line"
## The row a Make added: how long the client waits for the sim to publish it, how long it stays lit, the end of
## that spent fading.
const MADE_ROW_WAIT_MSEC := 15000
const MADE_ROW_LIT_MSEC := 3000
const MADE_ROW_FADE_SECONDS := 1.0
const MADE_ROW_LIT_ALPHA := 0.30
const MADE_ROW_META := "production_made_row"
const BAND_PICKER_META := "production_band_picker"
const BAND_ROW_META := "production_band_row"
const BAND_ALL_IDLE_META := "production_band_all_idle"
const BAND_START_META := "production_band_start"
const BAND_HEADING_FORMAT := "Bands to make %s"
const BAND_ALL_IDLE_LABEL := "All idle"
const BAND_TOTAL_EACH_FORMAT := "%d each · %d in all"
const BAND_TOTAL_ALL_FORMAT := "%d in all"
const BAND_RECIPE_TIP_FORMAT := "Makes it with %s"
const BAND_ROW_HEIGHT := 30.0
const BAND_NAME_MAX_WIDTH := 200.0
## The picker's order: idle bands, bands already making the good, bands busy with something else, bands that cannot.
const BAND_GROUP_IDLE := 0
const BAND_GROUP_MAKING := 1
const BAND_GROUP_BUSY := 2
const BAND_GROUP_CANNOT := 3
## **THE MAKE LIST** (a band's "What to make" page): its words, metas and look.
const MAKE_LIST_TITLE := "What to make"
## Every tile on the What to make page is this tall, so a tab's height is rows times it and the page can be as tall as
## its tallest tab: room for the art, a name of two lines, the count and the kit tile's "not used" line.
const MAKE_TILE_HEIGHT := 112.0
const MAKE_SEARCH_PLACEHOLDER := "Search"
const MAKE_NO_MATCH := "Nothing matches"
const PLACE_MAKE_META := "production_place_make"
const MAKE_SEARCH_META := "production_make_search"
const MAKE_TILE_META := "production_make_tile"
const MAKE_STEP_META := "production_make_step"
const MAKE_GROUP_META := "production_make_group"
## A kit's tile: how many of its people are equipped out of those it is for, a dash and "Not used" when
## nothing claims it.
const KIT_TILE_HELD_FORMAT := "%d of %d"
const KIT_TILE_HELD_NONE := "–"
const KIT_TILE_NOT_USED := "Not used"
const KIND_KIT := "kit"
const KIT_KEY_PREFIX := "kit:"
## What a tile the band cannot make now is dimmed to.
const MAKE_GREYED_ALPHA := 0.45
## How many of an item a kit order makes, in the picker.
const MAKE_COUNT_FORMAT := "make %d"
const MAKE_HOW_MANY := "Make how many?"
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
const MAKING_NOW_FORMAT := "%s"
const MAKING_NOTHING := ""
## The back button: the strip walkers' own arrow, then where it leads.
const BACK_FORMAT := "◀  %s"
const BACK_META := "production_back"
const BACK_MIN_HEIGHT := 36.0
## The benches rows' fixed columns, so the bar and the phrase line up row to row.
const ROW_PHRASE_WIDTH := 130.0
## The picker/strip glyph buttons draw their arrows at this size (the band panel's switcher draws 13 in a 24 box).
const STRIP_GLYPH_FONT_SIZE := 16
## The least font size anything drawn in the three panels may have.
const MIN_FONT_SIZE := 11
## A bench row on a good's page: the share of the row the name and the doing words take, the fixed rate column,
## the Make button's slot, and the words.
## Metas a good-page row's cells wear, so a harness can read their columns.
const GOOD_ROW_META := "production_good_row"
const GOOD_CELL_META := "production_good_cell"
const CELL_DOT := "dot"
const CELL_NAME := "name"
const CELL_DOING := "doing"
const CELL_BAR := "bar"
const CELL_RATE := "rate"
const ROW_RATE_WIDTH := 84.0
const ROW_MAKING_FORMAT := "Making %d"
const ROW_BUSY_FORMAT := "Busy with %s"
const ROW_MORE_FORMAT := " +%d more"
## The chip on an order its chief queued, and its hover.
const CHIEF_TAG_TEXT := "Chief"
const CHIEF_TAG_TOOLTIP := "Your chief queued this to equip a crew"
## The Chief chip's hover on an order for spare kit, and the line its opened row carries.
const CHIEF_SPARE_TAG_TOOLTIP := "Your chief queued this: extra kit up to his goal.\nOnly crafters with nothing else to do make it."
const DETAIL_SPARE_CAPTION := "Extra kit"
const DETAIL_SPARE := "Up to the chief's goal."
const DETAIL_SPARE_META := "production_detail_spare"
## The count of an order the chief or Auto queued is plain text, and its hover says who sets it.
const CHIEF_COUNT_TOOLTIP := "The chief sets this count"
const AUTO_COUNT_TOOLTIP := "Auto sets this count"
## The benches list's sub-heading: "3 bands · 1 working".
const BANDS_COUNT_ONE := "%d band"
const BANDS_COUNT_MANY := "%d bands"
const WORKING_COUNT_FORMAT := "%d working"
const COUNT_JOIN := " · "
## A bench card: the crew line, the overflow line, and the idle card's button.
const CARD_MORE_FORMAT := "+%d more"
const CARD_MAKE_SOMETHING := "Make something"
## The goods rail's line under its title (the scope's name).
const INPUT_HELD_FORMAT := "%s of %s"
const BENCH_ROW_FORMAT := "%s"
const WITHOUT_NOUN := "crafters"

## The state words — the legend rows and a bench row's chip tooltip.
const STATE_WORKING := "Working"
const STATE_QUEUED := "Queued"
## The state in full words, on a row's dot and in its opened detail.
const STATE_TIP_WORKING := "Working."
const STATE_TIP_WORKING_ONE := "Working. About 1 turn left."
const STATE_TIP_WORKING_FORMAT := "Working. About %d turns left."
const STATE_TIP_QUEUED := "Queued. Nobody is working on it yet."
const ORDER_STATE_WORDS_META := "production_order_state_words"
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
## Content widths (inside the card chrome) the detail views are sized to, in the wide stage: the good view's one
## column, one column of the bench, one column of the benches list's cards. Two columns add `COLUMN_SEPARATION`.
const GOOD_CONTENT_WIDTH := 560.0
## The place view is ONE column of rows; this is the widest content it asks for.
const PLACE_ROW_WIDTH := 780.0
const LIST_CARD_WIDTH := 460.0
## Up to this many bands the benches list is one column of cards; beyond it, two when the room allows.
## The widest empty stretch between neighbouring things in a detail row (text extents, not box edges).
const MAX_ROW_VOID := 200.0
## The column an order's or kit's name takes, so what follows it lines up row to row.
const NAME_COLUMN_WIDTH := 170.0
## A good-page bench row's fixed columns (name, what it is doing).
const ROW_NAME_WIDTH := 120.0
const ROW_DOING_WIDTH := 160.0
## The menu's narrowest width: today's detail minimum, what a short room shrinks it to.
const MENU_MIN_WIDTH := 360.0
## Clear space kept round the group inside its room, and between the strip and a panel.
const EDGE_MARGIN := 12.0
## The least live map left between the two panels while the room can afford it.
## Space between the two columns of a detail view.
const COLUMN_SEPARATION := 16
## The narrowest a goods tile is drawn: the rail's column count is as many of these as its width holds.
const TILE_MIN_WIDTH := 112.0
## A detail panel is no shorter than this, so a one-line good still reads as a card.

## Orders a bench card lists before it folds the rest into "+N more".
const CARD_MAX_ORDERS := 3
## Meta key an idle card's button wears, for a harness.
const CARD_MAKE_META := "card_make"
## The recipe rows (`ProductionRecipeRows`): the label column, the narrowest a material's column gets, and the art.
const RECIPE_LABEL_WIDTH := 88.0
const RECIPE_COST_MIN_WIDTH := 72.0
const RECIPE_COST_SEPARATION := 8
const RECIPE_COST_ICON_SIZE := 18.0
const RECIPE_COST_ICON_GAP := 4
const RECIPE_ITEM_ICON_SIZE := 30.0
const RECIPE_BOX_PADDING := 10
const RECIPE_HEAD_SEPARATION := 10
const RECIPE_ROW_SEPARATION := 4
const RECIPE_ROW_PADDING_H := 8
const RECIPE_ROW_PADDING_V := 4
const RECIPE_CHOSEN_ALPHA := 0.14
const RECIPE_BOX_META := "production_recipe_box"
const RECIPE_COST_META := "production_recipe_cost"
## Meta keys a bench card wears (its band's entity) and a tribe's heading in the benches list (its tribe id).
const BENCH_CARD_META := "production_bench_card"
const TRIBE_HEAD_META := "production_tribe_head"
const TRIBE_HEAD_TOOLTIP := "Show this tribe"
## How far a tribe's cards sit in from its heading, and the space above each heading.
const TRIBE_MEMBER_INDENT := 20
const TRIBE_GROUP_SEPARATION := 10
const CARD_PADDING := 10
const CARD_BORDER_ALPHA := 0.5
const CARD_FILL_ALPHA := 0.3
## A card's order progress bar, a little shorter than the place view's.
const CARD_BAR_WIDTH := 90.0

## The scope dropdown is as wide as its longest name needs, and no wider.
const SCOPE_PICKER_MIN_WIDTH := 150.0
## A tile's art box, and a bench row's mini state bar.
const TILE_ICON_SIZE := 30.0
const MINI_BAR_WIDTH := 60.0
const ROW_HOVER_ALPHA := 0.16
const ROW_CORNER_RADIUS := 4
const HOLLOW_DOT_BORDER := 1
const TILE_COLUMNS := 3
const TILE_MIN_HEIGHT := 76.0
const TILE_SEPARATION := 6
const TILE_NAME_FONT_SIZE := 12
## Lines a tile's name may take before it is cut.
const TILE_NAME_MAX_LINES := 2
const TILE_HELD_FONT_SIZE := 15
const TILE_RATE_FONT_SIZE := 11
const TILE_CORNER_RADIUS := 6
const TILE_BORDER_WIDTH := 1
const TILE_PICKED_BORDER_WIDTH := 2
const TILE_PADDING_H := 4
const TILE_PADDING_V := 6
const GROUP_HEAD_FONT_SIZE := BODY_FONT_SIZE
## How far a group's rows, pill and insertion line are set in under its heading.
const GROUP_INDENT := 18.0
const PANEL_PADDING := 12
const SECTION_SEPARATION := 14
const ROW_SEPARATION := 6
## THE TEXT SCALE sits beside the Band panel's (12-13 px rows, 14-15 px titles), one step up for the section titles.
## The carets and the strip's arrows are glyphs that render small for their size, so they keep their own larger sizes.
const TITLE_FONT_SIZE := 16
const NAME_FONT_SIZE := 14
const BODY_FONT_SIZE := 13
const SMALL_FONT_SIZE := 12
const CAP_FONT_SIZE := 11
## ---- the sections of a band's page ----
const SECTION_BENCH_HEAD := "Bench"
const BAND_SECTION_FONT_SIZE := NAME_FONT_SIZE
const BAND_SECTION_META := "production_band_section"
const SECTION_RULE_HEIGHT := 1.0
const SECTION_RULE_META := "production_section_rule"
## Between two Make-next rows: clearly more than between a row's name and its reason (none).
const SUGGESTION_SEPARATION := 12
const STRIP_FONT_SIZE := 14
const STRIP_SEPARATION := 8
const STRIP_BUTTON_SIZE := 32.0
const BAR_HEIGHT := 10.0
const STATE_DOT_SIZE := 12.0
## The dot's pointer target and column; the dot drawn in it is `STATE_DOT_SIZE`.
const STATE_DOT_TARGET := 16.0
const STATE_DOT_META := "production_state_dot"
## A queued order's ring is heavier than an idle bench's, so it reads on a dark row.
const QUEUED_DOT_BORDER := 2
const PLACE_ROW_PADDING_V := 5
## No order's rank picker open.
const NO_ORDER := -1
const CHIP_FONT_SIZE := 11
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


# ---- the one order row (a band's bench: orders, kit orders and parts, Make next, kits in use) -------------
## A closed row's height, the same for every kind of row.
const ORDER_ROW_HEIGHT := 36.0
## Gap between the rows of the list; the rows carry their own height.
const ORDER_LIST_SEPARATION := 1
## The fixed columns, left to right: caret | dot | icon | name | bar | count | status | up | remove.
const ROW_CARET_WIDTH := 18.0
## The caret is drawn at least as big as the body text reads (the small glyph renders tiny at body size).
const ROW_CARET_FONT_SIZE := 24
const ROW_ICON_SIZE := 24.0
const ROW_BAR_WIDTH := 80.0
## The count column holds `- 0 of 13 +`: a stepper on every order row. The words between the buttons have ONE width,
## that of the widest figures a count shows, so the buttons stand at the same x on every row however many digits the
## figures have (`ProductionOrderRow.count_width`).
const ROW_COUNT_WIDEST := "999 of 999"
const ROW_STEPPER_BUTTON := 24.0
const ROW_STEPPER_SEPARATION := 2
## The ↑ and ✕ slots, each wide enough that one Make button (Make next) fills the pair.
const ROW_BUTTON_SLOT := 40.0
## At the narrowest level the ↑ and ✕ slots and the gaps between columns tighten.
const ROW_BUTTON_SLOT_COMPACT := 36.0
const ROW_SEPARATION_COMPACT := 3
## The least the name column takes at each width level; it gets whatever the fixed columns leave.
const ROW_NAME_FULL := 170.0
const ROW_NAME_NO_BAR := 110.0
const ROW_NAME_COMPACT := 50.0
## A part of a kit indents its name by this much; every other column stays where it is.
## A part of a kit shifts as a WHOLE row by this much, taken out of its name column; a thin guide line runs down
## the left of the parts.
const ROW_PART_INDENT := 28.0
const ROW_GUIDE_WIDTH := 2.0
## How much heavier the open row's name is drawn.
const ROW_OPEN_EMBOLDEN := 0.6
## The width levels, widest first: all columns; no bar; no bar and no icon.
const ROW_LEVEL_FULL := 0
const ROW_LEVEL_NO_BAR := 1
const ROW_LEVEL_COMPACT := 2
## Cells of a row, for a harness to read each column's x by name.
const ROW_CELL_META := "production_row_cell"
const ROW_KEY_META := "production_row_key"
const CELL_CARET := "caret"
const CELL_GUIDE := "guide"
const CELL_ICON := "icon"
const CELL_STATUS := "status"
## The second line under a row's name: its marks, and a Make next consequence too long for the status column.
const CELL_MARKS := "marks"
const CELL_UP := "up"
const CELL_REMOVE := "remove"
const CELL_COUNT := "count"
## `made of total`, on every row.
const ROW_COUNT_FORMAT := "%d of %d"
## A kit's blocked part: `Spears: Short 1.2 bone`.
const ROW_PART_REASON_FORMAT := "%s: %s"
const ROW_CARET_OPEN := "▾"
const ROW_CARET_CLOSED := "▸"
const ROW_CARET_TOOLTIP := "Show or hide the details."
## An open order's labelled lines.
const DETAIL_PRIORITY := "Priority"
const DETAIL_CRAFTERS := "Crafters"
const DETAIL_GRADE := "Grade"
const DETAIL_RECIPE := "Recipe"
const DETAIL_SET_ASIDE := "Set aside"
const DETAIL_LENT := "Lent"
const DETAIL_LENT_FORMAT := "%d to the hunt"
## The space between an open order's state lines, the rule and its settings.
const DETAIL_BLOCK_SEPARATION := 8
## On a state line (its dot's state) and on a setting's value (its caption).
const DETAIL_STATUS_META := "production_detail_status"
const DETAIL_VALUE_META := "production_detail_value"
const DETAIL_LABEL_WIDTH := 80.0
const DETAIL_CREW_AT_TOOL_FORMAT := "%d at the %s"
const DETAIL_CREW_BY_HAND_FORMAT := "%d by hand"
const DETAIL_CREW_NONE := "None yet"
const DETAIL_CREW_SEPARATOR := " · "
## Kit parts' rows: what a part offers when opened.
const DETAIL_INDENT_COLUMNS := 2
## The bench heading, one line: the people crafting here, then the people with nothing to do.
const BENCH_PEOPLE_FORMAT := "%d crafting"
const BENCH_NOBODY := "No one crafting"
const BENCH_RUNNING_FORMAT := "%d of %d %s running"
const PLACE_HEAD_META := "production_place_head"

## The block an open row and what it reveals sit in: a lighter wash, a coloured left edge, space above and below.
const OPEN_BLOCK_FILL_ALPHA := 0.09
const OPEN_BLOCK_EDGE_WIDTH := 3
## How far left of the row its edge is drawn, into the group indent: the edge and a gap, clear of the grip.
const OPEN_BLOCK_REACH := 8.0
const OPEN_BLOCK_PAD_V := 4
const OPEN_BLOCK_META := "production_open_block"
## What Shift and a click on any count's − or + moves it by, and the words that say so on hover.
const COUNT_STEP_SHIFT := 10
const COUNT_SHIFT_HINT := "Shift-click to change it by %d." % COUNT_STEP_SHIFT
## The stepper's buttons on a kit row (whole kits), by kit order.
const KIT_COUNT_MINUS_META := "production_kit_count_minus"
const KIT_COUNT_PLUS_META := "production_kit_count_plus"
const KIT_COUNT_FLOOR_TOOLTIP := "Kits already made stay; this is the fewest it can ask for."
const KIT_COUNT_TOOLTIP := "How many kits this order asks for.\n" + COUNT_SHIFT_HINT

## ---- priority groups and drag and drop ----------------------------------------------------------------
## The grip at the far left of a draggable row: two columns of three dots, dim at rest and brighter on hover.
const ROW_GRIP_WIDTH := 14.0
const GRIP_DOT_RADIUS := 1.5
const GRIP_COLUMNS := 2
const GRIP_ROWS := 3
const GRIP_DOT_COLUMN_GAP := 5.0
const GRIP_DOT_ROW_GAP := 6.0
const GRIP_TOOLTIP := "Drag to change priority or order."
const CELL_GRIP := "grip"
## The three slim headings a bench's list is grouped under, and the metadata that names each.
const GROUP_HEAD_META := "production_group_head"
const GROUP_HEAD_PAD_TOP := 6
## What an empty group shows under its heading, so a player can see that rows move between groups.
const DROP_PILL_LABEL := "Drag here"
const DROP_PILL_META := "production_drop_pill"
const DROP_PILL_PAD_H := 12.0
const DROP_PILL_PAD_V := 2.0
const DROP_PILL_CORNER := 10
const DROP_PILL_EDGE := 1
const DROP_PILL_LIT_FILL_ALPHA := 0.18
## The one bright line showing where a drop will land.
const DROP_LINE_META := "production_drop_line"
const DROP_LINE_HEIGHT := 3.0
## While dragging: the source block's alpha, and the compact preview's width and offset from the cursor.
const DRAG_SOURCE_ALPHA := 0.4
const DRAG_PREVIEW_OFFSET := Vector2(14.0, 10.0)
const DRAG_PREVIEW_PAD := 6
## The list scrolls while the cursor is within this many pixels of the scroll area's top or bottom edge, at this speed.
const DRAG_SCROLL_EDGE := 40.0
const DRAG_SCROLL_SPEED := 500.0
const DRAG_UNIT_MARK := "production_bench_unit"
## A press that moves farther than this before it is released is not a click.
const CLICK_MOVE_TOLERANCE := 10.0
const DROP_LINE_Z := 20

## ---- the one menu ----------------------------------------------------------------------------------
## The menu's two sections: a heading line with a caret that opens and closes it, then a scrolling body.
const SECTION_GOODS := "goods"
const SECTION_BENCH := "bench"
const SECTION_HEAD_META := "production_section_head"
const SECTION_BODY_META := "production_section_body"
const SECTION_HEAD_HEIGHT := 32.0
const GOODS_HEAD_TEXT := "Goods on hand"
## ---- the goods column (left of the bench) ----
## A goods tile is art, a count and a rate: no name, so it is narrow and every tile in a tab is the same size.
const GOODS_TILE_WIDTH := 64.0
## Tall enough for the art, the count and the `+n` line with the tile's padding.
const GOODS_TILE_HEIGHT := 94.0
const GOODS_TILE_COLUMNS := 4
## The art is the tile's only label, so it is larger than a Make-page tile's.
const GOODS_TILE_ICON_SIZE := 30.0
## Top and bottom padding: room for the picked tile's border and clear space between it and the ring.
const GOODS_TILE_PADDING_V := 5
## A good with no art prints its name in this size, two lines at most, where the art would be.
const GOODS_TILE_NAME_FONT_SIZE := 11
## The slim strip a folded goods column leaves: just its caret.
const GOODS_FOLDED_WIDTH := 28.0
## The hairline between the goods column and the bench.
const GOODS_RULE_WIDTH := 1.0
## Clear space on EACH side of the hairline, so neither column touches it.
const GOODS_RULE_GAP := 12
const GOODS_RULE_ALPHA := 0.5
## The meta a tab carries its id on (`ProductionWidgets.tab`).
const TAB_META := "production_tab"
## A goods or What to make tab's icon, by its words (a `HudSprites` mark id).
const GROUP_TAB_MARKS := {
	SECTION_KITS: "kit_fallback",
	HudCraftingVocab.GROUP_HEADS[HudCraftingVocab.GROUP_KIT]: "equipment",
	HudCraftingVocab.GROUP_HEADS[HudCraftingVocab.GROUP_TOOL]: "carpenters_bench",
	HudCraftingVocab.GROUP_HEADS[HudCraftingVocab.GROUP_STOCK]: "timber",
}
## A tile's hover: the name, then what is held, then the rate.
const GOODS_TIP_HELD_FORMAT := "%s on hand"
const GOODS_TIP_RATE_FORMAT := "%s a turn"
## A scope's mark: in a section heading, and in a row, a picker entry or a back button.
const SCOPE_ICON_HEAD := 20.0
const SCOPE_ICON_ROW := 18.0
const SCOPE_ICON_META := "production_scope_icon"
## A stage glyph drawn in place of missing art is this share of the mark's box.
const SCOPE_GLYPH_SCALE := 0.8
## The mark a tribe wears (`HudSprites`).
const TRIBE_MARK_ID := "chief"
const SECTION_CARET_META := "production_section_caret"
const SECTION_TITLE_META := "production_section_title"
## The gap between the menu's parts (bar, headings, bodies).
const MENU_SEPARATION := 6
## A section caret is drawn larger than the bench rows' (24) so it reads beside the section title, and kept in full ink open or closed.
const SECTION_CARET_FONT_SIZE := 32
const SECTION_CARET_WIDTH := 28.0
