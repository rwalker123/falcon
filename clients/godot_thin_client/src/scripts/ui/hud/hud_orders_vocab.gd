class_name HudOrdersVocab

## **BAND ORDERS -- the chief's standing orders, in words** (#860, `docs/plan_labor_at_scale.md` ->
## "Band orders -- the chief"). Everything the Work tab's orders group, the stone/wood/food/fodder
## sheets and the hunt/gather sheets' chief strips SAY lives here, with the pure functions that pick
## which words: the order list a band shows, an order's state, its ETA, the summary line.
##
## The wire (`band_orders` on the band dict, `order_kind` / `chief_owned` on each labor row) is read
## through this module only, so a key is spelled once.

# ---- The wire -----------------------------------------------------------------------------------

const BAND_ORDERS_KEY := "band_orders"
const KIND_FOOD := "food"
const KIND_FODDER := "fodder"
const ROW_ORDER_KIND_KEY := "order_kind"
const ROW_CHIEF_OWNED_KEY := "chief_owned"
## A labor row's food figures (`product_of`). The need row is the hunt row that moves with its herd;
## the staffed keys sum to the sim's `staffing.total()`.
const ROW_NEED_KEY := "move_with_herd"
const ROW_SUSTAINABLE_YIELD_KEY := "sustainable_yield"
const ROW_REALIZED_YIELD_KEY := "realized_yield"
const ROW_EATEN_SHORTFALL_KEY := "eaten_shortfall"
const ROW_STANDING_YIELD_KEY := "standing_yield"
const ROW_STAFFED_KEYS: Array[String] = ["keepers_staffed", "kitted_staffed", "bare_staffed"]
## `leader_kind` 0 is no leader (`HudFormat.LEADER_KIND_NONE`); 2 is an elders' council.
const LEADER_KIND_NONE := 0
const LEADER_KIND_COUNCIL := 2

const ACTION_SET := "set"
const ACTION_RELEASE := "release"
const ACTION_CLAIM := "claim"
const COMMAND_SET_MESSAGE := "%s order set to keep %d."
const COMMAND_RELEASE_MESSAGE := "You are crewing it yourself."
const COMMAND_CLAIM_MESSAGE := "Handed to your leader."

const PRIORITY_HIGH := "high"
const PRIORITY_NORMAL := "normal"
const PRIORITY_LOW := "low"

# ---- The leader, by name -------------------------------------------------------------------------

const COUNCIL_SUBJECT := "The elders"
const COUNCIL_SUBJECT_LOWER := "the elders"
const GROUP_TITLE_FORMAT := "%s's orders"
const COUNCIL_GROUP_TITLE := "The elders' orders"
const POSSESSIVE_FORMAT := "%s's"
const COUNCIL_POSSESSIVE := "The elders'"

# ---- The order line ------------------------------------------------------------------------------

const ORDER_NAMES := {KIND_FOOD: "Food", KIND_FODDER: "Fodder"}
const ORDER_ICONS := {KIND_FOOD: "🍖", KIND_FODDER: "🌾"}
## The `HudSprites` mark each order line draws in its icon column (`hud/food.png`, `hud/wood.png`,
## `hud/stone.png`); `order_icon`'s glyph is the fallback on a null texture, and an order with no entry
## here keeps its glyph. Fodder is not here: it wears the crop-role FODDER mark (`ORDER_CROP_ROLE_MARKS`).
const ORDER_MARKS := {KIND_FOOD: "food", "wood": "wood", "stone": "stone"}
## Orders whose mark is a `CropRoleSprites` role rather than a `HudSprites` mark: the Fodder order draws
## the tile card's bound bale, which already means "feed for animals" on this same dark panel.
const ORDER_CROP_ROLE_MARKS := {KIND_FODDER: FoodIcons.CROP_ROLE_FODDER}
const ORDER_NAME_META := &"band_order_name"
const ORDER_LINE_META := &"band_order_line"
const ORDER_STATE_META := &"band_order_state"
const ORDER_CREW_BAR_META := &"band_order_crew_bar"
const ORDER_SUMMARY_META := &"band_order_summary"
const ORDER_ALSO_META := &"band_order_also"
const ORDER_GROUP_META := &"band_orders_group"
const ORDER_PRIORITY_META := &"band_order_priority"
## The order line's ways in to its sheet, and the kit clause that opens the bench (playtest: the sheet was
## findable only from a name that did not look clickable).
const ORDER_DETAIL_META := &"band_order_detail"
const ORDER_OPEN_META := &"band_order_open"
const ORDER_KIT_META := &"band_order_kit"
const OPEN_CHEVRON := "›"
const OPEN_TIP_FORMAT := "Set %s %s order"                     # "Set Orrin's food order"
const COUNCIL_POSSESSIVE_LOWER := "the elders'"
const OPEN_CHEVRON_FONT_SIZE := 16
## `· short 3 hoes, 2 spears`: appended in amber to the state; pressing it opens the crafting bench.
const KIT_CLAUSE_FORMAT := "· short %s"
const KIT_ITEM_FORMAT := "%d %s"
const KIT_ITEM_SEPARATOR := ", "
const KIT_TIP_ROW_FORMAT := "%s needs %s"                      # "Tended Patch (29, 24) needs 3 hoes"
const KIT_TIP_BENCH_LINE := "Open the bench in Production"

const LINE_TURNS_FORMAT := "· %s"
const LINE_RELEASED_FORMAT := "· %s"
const LINE_MATERIAL_FORMAT := "· %s on hand"
const TURNS_ONE := "%d turn"
const TURNS_MANY := "%d turns"
const HANDS_ONE := "%d hand"
const HANDS_MANY := "%d hands"
const PRIORITY_CHIP_FORMAT := "Priority: %s"

const STATE_FALLING_HOLD_FORMAT := "Falling — %s short of keeping up"
const STATE_FALLING_SUPPLY_FORMAT := "Falling %s a turn — %s"
## Why the supply is short, per order kind: the words after the dash. A material is the stands'.
const SUPPLY_SHORT_WORDS := {
    KIND_FOOD: "the land gives too little",
    KIND_FODDER: "the patches give too little",
}
const SUPPLY_SHORT_MATERIAL_WORDS := "the stands regrow too little"
const STATE_HOLDING_FORMAT := "Holding — no hands to refill (%d wanted)"
const STATE_SLOW_FORMAT := "Refilling slowly — %s short"
## WHAT HOLDS A REFILL UP (`limit` on the wire): "" nothing named, "hands" the band is short of workers,
## "kit" the idle hands would lack the item in `limit_item`, "land" the order's sites cannot give more.
const LIMIT_KEY := "limit"
const LIMIT_ITEM_KEY := "limit_item"
const LAND_GIVES_KEY := "land_gives"
const LIMIT_NONE := ""
const LIMIT_HANDS := "hands"
const LIMIT_KIT := "kit"
const LIMIT_LAND := "land"
const LIMIT_COUNT_KEY := "limit_count"
const STATE_HOLDING_BARE := "Holding"
const STATE_SLOW_BARE := "Refilling slowly"
const STATE_HOLDING_KIT_FORMAT := "Holding — short %s to refill"
const STATE_SLOW_KIT_FORMAT := "Refilling slowly — short %s"
## `Holding — the patches near camp give 4.2 a turn at most` / `... give too little` (no figure on the wire).
const STATE_HOLDING_LAND_FORMAT := "Holding — %s"
const STATE_SLOW_LAND_FORMAT := "Refilling slowly — %s"
const LAND_GIVES_FORMAT := "the %s near camp give %.1f a turn at most"
const STATE_FALLING_LIMIT_FORMAT := "Falling — %s"
const STATE_FALLING_BARE := "Falling"
const KIT_SHORT_PHRASE_FORMAT := "short %s"
const LAND_GIVES_NOTHING_FORMAT := "the %s near camp give too little"
## What the order's sites are called: food and fodder have patches, a material has stands.
const LAND_SITE_WORDS := {KIND_FOOD: "patches", KIND_FODDER: "patches"}
const LAND_SITE_MATERIAL_WORDS := "stands"
const LIMIT_TIP_HANDS := "The band has no more hands to send."
const LIMIT_TIP_KIT_FORMAT := "Hands are free, but the band has no more %s to give them."
const LIMIT_TIP_LAND := "More hands would not bring in more: the sites in reach give no more than this."
const STATE_AT_TARGET := "At target"
## The goal the order works toward is the Stores tab's (#1075): the state names it and the value links there.
const ORDER_GOAL_LINK_META := &"band_order_goal_link"
const STATE_HOLD_LEAD := "Holding at"
const STATE_REFILL_LEAD := "Refilling · back to"
const GOAL_LINK_TIP := "Set the goal on the Stores tab"
const STATE_REFILL_ETA_FORMAT := "Refilling · back to %s in ≈%s"
const STATE_REFILL_FORMAT := "Refilling · back to %s"
const TONE_PLAIN := &"plain"
const TONE_OK := &"ok"
const TONE_WARN := &"warn"
const TONE_BAD := &"bad"

## The crew bar: keeps up / refills / short, and the key under the group.
const CREW_KEEPS := "keeps up"
const CREW_REFILLS := "refills"
const CREW_SHORT := "short"
const CREW_TIP_FORMAT := "%d keep up with what the band uses · %d refill"
const CREW_TIP_SHORT_FORMAT := " · %d short"
const CREW_BAR_WIDTH := 54.0
## A short hand is drawn at this fraction of the warn colour, so a gap reads as missing and not as a
## working crew.
const CREW_SHORT_ALPHA := 0.45

## The summary is `56 / 80` and the workers' mark, then an alert mark only while an order waits or falls (#1077). The number's hover
## names where the working-age hands are; the alert's hover says which orders and why.
const SUMMARY_NUMBER_FORMAT := "%d / %d"
const SUMMARY_ICON_PEOPLE := "hud:workers"
const SUMMARY_ICON_ALERT := "symbol:warn"
const SUMMARY_ICON_SIDE := 14.0
const SUMMARY_TIP_ORDERS_FORMAT := "%d on %s orders"
const SUMMARY_TIP_YOURS_FORMAT := "%d on yours"
const SUMMARY_TIP_IDLE_FORMAT := "%d idle"
const SUMMARY_TIP_PART_FORMAT := "%d %s"
## A part named by a standing job reads `3 in roles`; one named by what the hands are doing reads `2 walking home`.
const SUMMARY_TIP_JOB_PART_FORMAT := "%d in %s"
const SUMMARY_TIP_JOB_PARTS: PackedStringArray = ["roles"]
const SUMMARY_TIP_JOIN := ", "
## `Stone and Wood wait for free hands` / `Stone waits for free hands`; `Food is running down: not enough hands`.
const SUMMARY_WAIT_HANDS_FORMAT := "%s %s for free hands"
const SUMMARY_DOWN_HANDS_FORMAT := "%s %s running down: not enough hands"
const SUMMARY_DOWN_REASON_FORMAT := "%s %s running down — %s"
const SUMMARY_DOWN_FORMAT := "%s %s running down"
const SUMMARY_WAIT_REASON_FORMAT := "%s %s — %s"
const SUMMARY_WAIT_FORMAT := "%s %s"
const SUMMARY_WAIT_ONE := "waits"
const SUMMARY_WAIT_MANY := "wait"
const SUMMARY_ARE_ONE := "is"
const SUMMARY_ARE_MANY := "are"
const ORDER_SUMMARY_ALERT_META := &"band_order_alert"
const NAMES_AND := " and "
const NAMES_SEPARATOR := ", "

# ---- The group's folds ---------------------------------------------------------------------------

## The shown orders in the order they matter: Food, Fodder, then the materials in wire order.
const ORDER_RANK := {KIND_FOOD: 0, KIND_FODDER: 1}
const MATERIAL_RANK := 2
const RESERVE_ONE_FORMAT := "+%d site in reserve"
const RESERVE_MANY_FORMAT := "+%d sites in reserve"
const ORDER_CARET_META := &"band_order_caret"
const ORDER_RESERVE_META := &"band_order_reserve"
const CARET_OPEN_TIP := "Hide the sites under this order"
const CARET_CLOSED_TIP := "Show the sites under this order"
const RESERVE_OPEN_TIP := "Hide the reserve sites"
const RESERVE_CLOSED_TIP := "Show the reserve sites"
const CARET_WIDTH := 16.0
const CARET_HEIGHT := 18.0
const CARET_TRIANGLE_SIDE := 7.0
const RESERVE_INDENT := 22

const ALSO_FORMAT := "↳ Also +%s %s from %s"
const ALSO_UNDER_FORMAT := "listed under %s"
const ALSO_AMOUNT_FORMAT := "%.2f"
const ALSO_FODDER_WORD := "fodder"
const ALSO_FOOD_WORD := "food"

# ---- Also coming in: what no order asks for -----------------------------------------------------

const BY_PRODUCTS: Array[String] = ["hide", "bone", "fibre"]
const BY_PRODUCT_NAMES := {"hide": "Hide", "bone": "Bone", "fibre": "Fibre"}
const BY_PRODUCT_ICONS := {"hide": "🦌", "bone": "🦴", "fibre": "🧵"}
## The `HudSprites` mark each by-product line draws (`hud/hide.png`, `hud/bone.png`, `hud/fibre.png`);
## `BY_PRODUCT_ICONS` is the fallback on a null texture.
const BY_PRODUCT_MARKS := {"hide": "hide", "bone": "bone", "fibre": "fibre"}
## The by-product mark's art box: these lines are a size smaller than the order lines above them.
const BY_PRODUCT_ICON_ART_PX := 16.0
const BY_PRODUCT_SOURCE := {"hide": "hunting", "bone": "hunting", "fibre": "gathering"}
const BY_PRODUCT_ON_HAND_FORMAT := "%s · %s on hand"
const BY_PRODUCT_GAIN_FORMAT := "+%.1f a turn from %s"
const BY_PRODUCT_META := &"band_order_by_product"

# ---- The sheets ---------------------------------------------------------------------------------

const CHIEF_BOX_TAG := "Chief's order"
const CHIEF_KEEPS_MATERIAL_FORMAT := "%s %s on hand"           # "Orrin keeps stone on hand"
const CHIEF_KEEPS_FOOD_FORMAT := "%s the band fed"             # "Orrin keeps the band fed"
const CHIEF_KEEPS_FODDER_FORMAT := "%s the herds fed"
const PRIORITY_LABEL := "Priority"
const KEEP_MIN := 1

const CREW_NOUNS := {"stone": "diggers", "wood": "foresters"}
const CREW_BOX_FOOD := "Food sources"
const CREW_BOX_FODDER := "Fodder land"
const SENDS_FORMAT := "%s %d %s this turn"                      # "Orrin sends 5 diggers this turn"
const SENDS_TO_FORMAT := "%s %d to %s this turn"                # "Orrin sends 14 to food this turn"
const AT_TARGET_NOBODY_FORMAT := "At target — nobody %s this turn"
const NOBODY_VERBS := {"stone": "digs", "wood": "cuts"}
const SPLIT_FORMAT := "%d with %s · %d bare-handed"
const SPLIT_KIT_WORDS := {"stone": "sleds", "wood": "axes"}
const HOLD_REFILL_FORMAT := "%d keep up with what the band uses, %s toward %d."
const REFILL_ONE := "%d refills"
const REFILL_MANY := "%d refill"
const SITE_NAME_FORMAT := "%s (%d, %d)"
const SITE_COORDS_FORMAT := "(%d, %d)"
const LEAVES_STANDS := "He leaves every stand to grow back."
const LEAVES_STANDS_COUNCIL := "They leave every stand to grow back."
const STANDS_SHORT_FORMAT := "⚠ Stands in reach regrow %.1f wood a turn — %s uses %.1f."
const AT_TARGET_DIGGERS_FORMAT := "Diggers go back to work the turn stone drops below %d."
const STOCK_FINITE_FORMAT := "%d of %d %s left in this rock. %s does not come back."
const STOCK_RENEWS_FORMAT := "%d of %d %s standing here. %s grows back."

const NEXT_TURN_LABEL := "Next turn"
const NEXT_TURN_NOTHING_FORMAT := "Nothing %s while the pile is full."
const NEXT_TURN_BACK_FORMAT := "Back to %s in ≈%s."
const NEXT_TURN_FALLS_FORMAT := "%s falls %.2f a turn."
const AFTER_EATING_FORMAT := "%s after eating"

const CREW_IT_YOURSELF := "Crew it yourself"
## The tile sheet's per-stand strip (a chief's stand, a player's stand, an empty site) and the order
## sheet's whole-kind release.
const CREW_STAND_YOURSELF := "Crew this stand yourself"
const STRIP_STAND_FORMAT := "%s this stand for "
const OFFER_STAND_FORMAT := "%s could %s this stand for you"
const NO_ROW_NOTE_FORMAT := "%s keeps %s — what you %s here counts toward his order."
const NO_ROW_NOTE_COUNCIL_FORMAT := "%s keep %s — what you %s here counts toward their order."
const CREW_ALL_FORMAT := "Crew all %s yourself"
const CREW_ALL_TIP_FORMAT := "Takes %s %d %s %s back to you"
const STAND_SINGULAR := "stand"
const STAND_PLURAL := "stands"
const CHIEF_STAND_DISABLED_TIP_FORMAT := "%s this while the order runs it. Press Crew this stand yourself to take it back."
## What the player does on a stand of each material, in the infinitive ("what you cut here").
const PLAYER_VERBS := {"wood": "cut", "stone": "dig"}
## The header portrait's tooltip: `Dara, chief of Moonhollow` / `The elders of Moonhollow`.
const PORTRAIT_TIP_FORMAT := "%s, chief of %s"
const COUNCIL_PORTRAIT_TIP_FORMAT := "The elders of %s"
## The portrait beside the orders group's header: one to two lines of header text tall.
const GROUP_PORTRAIT_SIZE := 28.0
const GROUP_HEADER_SEPARATION := 6
const GROUP_PORTRAIT_META := &"band_order_group_portrait"
const HAND_IT_FORMAT := "Hand it to %s"
## A released order's state line on the Work tab: the player crews it, and the link hands it back.
const CREWED_BY_YOU := "You crew it — "
const ORDER_HAND_BACK_META := &"band_order_hand_back"
const ORDER_RELEASED_META := &"band_order_released"
const DONE := "Done"
const OFFER_MATERIAL_FORMAT := "%s could keep %s on hand for you."
const OFFER_ROW_FORMAT := "%s could %s this for the %s order."
const STRIP_ROW_FORMAT := "%s this for "
const STRIP_ROW_LINK_FORMAT := "the %s order"
const STRIP_ROW_END := "."
## Source kind -> [what the chief does (singular verb), the same unconjugated], per order.
const ROW_VERBS := {
    KIND_FOOD: {"hunt": "hunts", "forage": "gathers"},
    KIND_FODDER: {"hunt": "cuts", "forage": "cuts"},
    "wood": {"extract": "cuts"},
    "stone": {"extract": "digs"},
}

const FOOD_EATS_FORMAT := "%s eats %.1f food a turn."
const FODDER_EATS_FORMAT := "The herds eat %.1f fodder a turn beyond their range."
const FODDER_NO_HERDS_FORMAT := "No tamed or penned herd eats fodder yet. The order starts the turn %s keeps one."
const WHAT_EATS_IT := "What eats it"
const PEN_FODDER_FORMAT := "%.1f fodder a turn"
const PEN_SPLIT_TIP_FORMAT := "Range covers %d%% of what this herd eats; fodder covers the rest."
const PEN_SPLIT_KEY := "Green is what each herd's range covers; the rest is fodder."
const PEN_NAME_FORMAT := "%s (%d, %d)"
const PEN_BAR_HEIGHT := 6.0

const SRC_BEST := "Best"
const SRC_LEARNING := "Learning"
const SRC_FLOOR_YOURS_FORMAT := "%d%% left · yours"
const ROW_HARVEST_FORMAT := "Harvest (%d, %d)"
const SRC_TAKE_FORMAT := "+%.2f"
const EASE_BEST_FORMAT := "Every row works at Best and never overdraws."
const EASE_LEARNING_FORMAT := "Above %d turns, every row eases to Learning."
const CUT_BEST_FORMAT := "%s every meadow at Best and never overdraws."
const NO_ROWS := "Nobody is sent while the order is met."
const BYPRODUCT_FORMAT := "Also brings in hide +%.1f and bone +%.1f a turn."
## The Next turn total's split: the chief's possessive, his crews' figure, the player's.
const TAKE_SPLIT_TOOLTIP_FORMAT := "%s crews: +%.2f\nYour crews: +%.2f"

const CHIEF_ROW_DISABLED_TIP_FORMAT := "%s this while the order runs it. Press Crew it yourself to take it back."

## The widths/heights a sheet section is drawn at.
const PORTRAIT_SMALL := 32.0
const SECTION_SEPARATION := 6
const BOX_PADDING := 8
const SRC_ROW_SEPARATION := 8
const SRC_NAME_MIN_WIDTH := 120.0
const GROUP_PADDING := 8
const GROUP_SEPARATION := 4
const ORDER_ICON_WIDTH := 18.0
## The order mark's art box: the whole icon column, since the log and the block are wider than tall.
const ORDER_ICON_ART_PX := ORDER_ICON_WIDTH
const LINE_FONT_SIZE := 12
const SMALL_FONT_SIZE := 10
const STATE_FONT_SIZE := 11
const NAME_FONT_SIZE := 13
const ALSO_FONT_SIZE := 11
const KEY_SWATCH := 8.0

# ---- Reading the wire ---------------------------------------------------------------------------

## Does this band have a leader at all (so band orders exist for it)?
static func has_leader(band: Dictionary) -> bool:
    return int(band.get("leader_kind", LEADER_KIND_NONE)) != LEADER_KIND_NONE \
        and String(band.get("leader_name", "")).strip_edges() != ""

static func is_council(band: Dictionary) -> bool:
    return int(band.get("leader_kind", LEADER_KIND_NONE)) == LEADER_KIND_COUNCIL

## Every order the band's wire holds, in wire order.
static func all_orders(band: Dictionary) -> Array:
    var out: Array = []
    for entry in band.get(BAND_ORDERS_KEY, []):
        if entry is Dictionary:
            out.append(entry)
    return out

## The orders the Work tab shows: EVERY order the wire holds, in its order. **Nothing is hidden for having
## no consumers** — `BandPanelController._orders_items` files chief rows under an order by kind, so an
## order dropped here would leave its rows drawn nowhere and the Food line's `listed under Fodder` naming a
## heading that is not on screen.
static func shown_orders(band: Dictionary) -> Array:
    if not has_leader(band):
        return []
    var out: Array = all_orders(band).duplicate()
    # Rank pass: Food, Fodder, then the materials in wire order.
    var ranked: Array = []
    for rank in range(MATERIAL_RANK + 1):
        for order in out:
            if order_rank(String(order.get("kind", ""))) == rank:
                ranked.append(order)
    return ranked

static func order_rank(kind: String) -> int:
    return int(ORDER_RANK.get(kind, MATERIAL_RANK))

static func order_of(band: Dictionary, kind: String) -> Dictionary:
    if not has_leader(band):
        return {}
    for order in all_orders(band):
        if String(order.get("kind", "")) == kind:
            return order
    return {}

static func is_turns_kind(kind: String) -> bool:
    return kind == KIND_FOOD or kind == KIND_FODDER

## Is a row one the chief runs -- the wire's own bool, and the order that lists it.
static func row_is_chiefs(row: Dictionary) -> bool:
    return bool(row.get(ROW_CHIEF_OWNED_KEY, false)) and row_order_kind(row) != ""

static func row_order_kind(row: Dictionary) -> String:
    return String(row.get(ROW_ORDER_KIND_KEY, ""))

static func is_chief_owned(order: Dictionary) -> bool:
    return bool(order.get("chief_owned", false))

## The orders the chief is working: a released order (`chief_owned` false) is the player's and is left out.
static func chief_orders(orders: Array) -> Array:
    var out: Array = []
    for order in orders:
        if is_chief_owned(order as Dictionary):
            out.append(order)
    return out

# ---- Names ---------------------------------------------------------------------------------------

## "Orrin" / "The elders" -- the subject of a sentence.
static func who(band: Dictionary) -> String:
    return COUNCIL_SUBJECT if is_council(band) else String(band.get("leader_name", "")).strip_edges()

## ...mid-sentence: "Hand it to Orrin" / "Hand it to the elders".
static func who_lower(band: Dictionary) -> String:
    return COUNCIL_SUBJECT_LOWER if is_council(band) else String(band.get("leader_name", "")).strip_edges()

## The subject and its verb agreeing: `("keeps")` -> "Orrin keeps" / "The elders keep".
static func who_verb(band: Dictionary, singular_verb: String) -> String:
    var verb := singular_verb
    if is_council(band) and verb.ends_with("s"):
        verb = verb.substr(0, verb.length() - 1)
    return "%s %s" % [who(band), verb]

static func possessive(band: Dictionary) -> String:
    return COUNCIL_POSSESSIVE if is_council(band) else POSSESSIVE_FORMAT % who(band)

## "Orrin's" / "the elders'" -- the possessive mid-sentence.
static func possessive_lower(band: Dictionary) -> String:
    return COUNCIL_POSSESSIVE_LOWER if is_council(band) else possessive(band)

## `Set Orrin's food order`: the tooltip on every way in to the order's sheet.
static func open_tip(band: Dictionary, kind: String) -> String:
    return OPEN_TIP_FORMAT % [possessive_lower(band), order_name(kind).to_lower()]

## **WHAT ONE ROW IS SHORT OF**, off its `kit_toe` lines: `{on-screen item name: count short}`. The count is
## `required - filled` rounded UP (a sub-unit gap is a unit still to make), the name the roster's display name
## lower-cased -- never the id. A line the roster has no name for is skipped, like the row's own warning.
static func row_kit_short(toe: Array, item_names: Dictionary) -> Dictionary:
    var short: Dictionary = {}
    for line_variant in toe:
        if not (line_variant is Dictionary) or not HudWorkVocab.pool_toe_row_is_short(line_variant):
            continue
        var line: Dictionary = line_variant
        var item := String(item_names.get(String(line.get(HudBandLaborState.POOL_TOE_ITEM_KEY, "")), "")) \
            .strip_edges().to_lower()
        if item == "":
            continue
        var required := maxf(float(line.get(HudBandLaborState.POOL_TOE_REQUIRED_KEY, 0.0)), 0.0)
        var filled := clampf(float(line.get(HudBandLaborState.POOL_TOE_FILLED_KEY, 0.0)), 0.0, required)
        short[item] = int(short.get(item, 0)) + maxi(ceili(required - filled), 0)
    return short

## `{lower-cased display name: {one, many}}`, from the roster's own singular and plural.
static var _item_words: Dictionary = {}

static func set_item_words(display_names: Dictionary, count_names: Dictionary) -> void:
    _item_words = {}
    for id in count_names:
        var name := String(display_names.get(id, "")).strip_edges().to_lower()
        if name != "":
            _item_words[name] = count_names[id]

## The item `count` of which are meant: `1 axe`, `3 sleds`. A name the roster gives no words for stands.
static func counted_item(name: String, count: int) -> String:
    var words: Dictionary = _item_words.get(name, {})
    var key: String = HudStoresVocab.COUNT_NAME_ONE if count == 1 else HudStoresVocab.COUNT_NAME_MANY
    return String(words.get(key, name)).to_lower()

## `3 hoes, 2 spears`: items sorted by the count short, descending (ties by name).
static func kit_items_text(short: Dictionary) -> String:
    var names: Array = short.keys()
    names.sort_custom(func(a: String, b: String) -> bool:
        if int(short[a]) != int(short[b]):
            return int(short[a]) > int(short[b])
        return a < b)
    var parts: Array[String] = []
    for item in names:
        var count := int(short[item])
        parts.append(KIT_ITEM_FORMAT % [count, counted_item(item, count)])
    return KIT_ITEM_SEPARATOR.join(PackedStringArray(parts))

## **THE ORDER LINE'S KIT CLAUSE** from `entries` (`{name, short}` per chief row of the order):
## `{clause: "· short 3 hoes", tip: one line per short row}`, or `{}` where nothing is short.
## `skip_item` (a lower-cased roster name) is left out: the state line names it already.
static func kit_clause(entries: Array, skip_item: String = "") -> Dictionary:
    var total: Dictionary = {}
    var lines: Array[String] = []
    for entry_variant in entries:
        var entry: Dictionary = entry_variant
        var short: Dictionary = (entry.get("short", {}) as Dictionary).duplicate()
        short.erase(skip_item)   # the state line already names this one
        if short.is_empty():
            continue
        for item in short:
            total[item] = int(total.get(item, 0)) + int(short[item])
        lines.append(KIT_TIP_ROW_FORMAT % [String(entry.get("name", "")), kit_items_text(short)])
    if total.is_empty():
        return {}
    lines.append(KIT_TIP_BENCH_LINE)
    return {"clause": KIT_CLAUSE_FORMAT % kit_items_text(total), "tip": "\n".join(PackedStringArray(lines))}

static func group_title(band: Dictionary) -> String:
    return COUNCIL_GROUP_TITLE if is_council(band) else GROUP_TITLE_FORMAT % who(band)

static func order_name(kind: String) -> String:
    if ORDER_NAMES.has(kind):
        return String(ORDER_NAMES[kind])
    return kind.capitalize()

static func order_mark(kind: String) -> String:
    return String(ORDER_MARKS.get(kind, ""))

static func order_icon(kind: String) -> String:
    if ORDER_ICONS.has(kind):
        return String(ORDER_ICONS[kind])
    return FoodIcons.for_material(kind)

static func priority_face(level: String) -> String:
    return String(HudWorkVocab.WORK_PRIORITY_FACES.get(HudWorkVocab.work_priority_of(level), "Normal"))

static func hands(count: int) -> String:
    return (HANDS_ONE if count == 1 else HANDS_MANY) % count

static func turns(count: int) -> String:
    return (TURNS_ONE if count == 1 else TURNS_MANY) % count

# ---- The order's numbers --------------------------------------------------------------------------

static func target_text(order: Dictionary) -> String:
    var target := int(order.get("target", 0))
    return turns(target) if is_turns_kind(String(order.get("kind", ""))) else str(target)

static func have_text(order: Dictionary) -> String:
    var on_hand := float(order.get("on_hand", 0.0))
    if is_turns_kind(String(order.get("kind", ""))):
        return turns(int(floorf(on_hand)))
    return "%.1f on hand" % on_hand

## A released order's detail, no target (nothing is being worked toward it): `· 12 turns` / `· 12.4 on hand`.
static func released_line_text(order: Dictionary) -> String:
    return LINE_RELEASED_FORMAT % have_text(order)

## `· 12 turns` / `· 12.4 on hand` -- the goal is not on this line any more, it is the state's link (Stores owns it).
static func line_text(order: Dictionary) -> String:
    if is_turns_kind(String(order.get("kind", ""))):
        return LINE_TURNS_FORMAT % have_text(order)
    return LINE_MATERIAL_FORMAT % ("%.1f" % float(order.get("on_hand", 0.0)))

## The goal as the state line words it: the Stores row's `goal_value` (turns for food and fodder, units otherwise), else the
## order's own target.
## The order with its `target` replaced by the Stores row's goal (when the row carries one), so every reading of
## "at target" / "refilling to" uses the same number the goal link prints.
static func with_goal(band: Dictionary, order: Dictionary) -> Dictionary:
    var row := HudStoresVocab.row_of(band, String(order.get("kind", "")))
    if row.is_empty() or int(row.get("goal_value", 0)) <= 0:
        return order
    var goaled := order.duplicate()
    goaled["target"] = int(row["goal_value"])
    return goaled

static func goal_text(band: Dictionary, order: Dictionary) -> String:
    var row := HudStoresVocab.row_of(band, String(order.get("kind", "")))
    if not row.is_empty() and int(row.get("goal_value", 0)) > 0:
        var value := int(row["goal_value"])
        return turns(value) if is_turns_kind(String(order.get("kind", ""))) else str(value)
    return target_text(order)

## Split a refill / at-target state into `{lead, tail}` around the goal value, or `{}` for any other state (a warning
## state names no goal): `Refilling · back to` + goal + ` in ≈3 turns`, `Holding at` + goal.
static func goal_state_parts(order: Dictionary, state_text: String) -> Dictionary:
    if state_text == STATE_AT_TARGET:
        return {"lead": STATE_HOLD_LEAD, "tail": ""}
    if state_text.begins_with(STATE_REFILL_LEAD):
        var rest := state_text.trim_prefix(STATE_REFILL_LEAD + " " + target_text(order))
        return {"lead": STATE_REFILL_LEAD, "tail": rest}
    return {}

## Whole turns until the order is back at its target, rounded up, or `-1` when the take does not
## outrun the draw (so there is no honest figure).
static func eta_turns(order: Dictionary) -> int:
    var draw := float(order.get("draw", 0.0))
    var take := float(order.get("take", 0.0))
    var gap := float(order.get("target", 0)) - float(order.get("on_hand", 0.0))
    if take <= draw or gap <= 0.0:
        return -1
    var surplus := take - draw
    var raw := gap * draw / surplus if is_turns_kind(String(order.get("kind", ""))) else gap / surplus
    return maxi(ceili(raw - 0.000001), 1)

static func crew_of(order: Dictionary) -> int:
    return int(order.get("hold_heads", 0)) + int(order.get("refill_heads", 0))

static func hold_short(order: Dictionary) -> int:
    return maxi(int(order.get("hold_wanted", 0)) - int(order.get("hold_heads", 0)), 0)

static func refill_short(order: Dictionary) -> int:
    return maxi(int(order.get("refill_wanted", 0)) - int(order.get("refill_heads", 0)), 0)

## Is the order falling in earnest: the take under the draw AND something holding the order up -- a hold
## crew short, or a named `limit` (kit, land or hands).
static func is_falling(order: Dictionary) -> bool:
    return float(order.get("take", 0.0)) < float(order.get("draw", 0.0)) \
        and (hold_short(order) > 0 or String(order.get(LIMIT_KEY, LIMIT_NONE)) != LIMIT_NONE)

## Is the order held up by a limit that is not hands (kit only) and still short of its target? Those
## enter the limit-worded state even with no hands short.
static func is_limit_held(order: Dictionary) -> bool:
    var limit := String(order.get(LIMIT_KEY, LIMIT_NONE))
    return limit == LIMIT_KIT \
        and float(order.get("on_hand", 0.0)) < float(order.get("target", 0))

## **WHY THE ORDER IS HELD UP, in words** for kit / land: `short 7 baskets`,
## `the patches near camp give 4.2 a turn at most`. `""` for hands, no limit, or a kit limit with nothing countable. The Falling line, the slow line and the summary all use this one phrase.
static func limit_phrase(order: Dictionary, item_names: Dictionary) -> String:
    var kind := String(order.get("kind", ""))
    var words := String(LAND_SITE_WORDS.get(kind, LAND_SITE_MATERIAL_WORDS))
    match String(order.get(LIMIT_KEY, LIMIT_NONE)):
        LIMIT_KIT:
            var count := int(order.get(LIMIT_COUNT_KEY, 0))
            if count <= 0:
                count = hold_short(order) + refill_short(order)
            var noun := kit_noun(order, item_names, count) if count > 0 else ""
            return (KIT_SHORT_PHRASE_FORMAT % noun) if noun != "" else ""
        LIMIT_LAND:
            var gives := float(order.get(LAND_GIVES_KEY, 0.0))
            return (LAND_GIVES_FORMAT % [words, gives]) if gives > 0.0 else (LAND_GIVES_NOTHING_FORMAT % words)
    return ""

static func limit_tip(order: Dictionary, item_names: Dictionary) -> String:
    match String(order.get(LIMIT_KEY, LIMIT_NONE)):
        LIMIT_KIT:
            return LIMIT_TIP_KIT_FORMAT % kit_item_name(order, item_names)
        LIMIT_LAND:
            return LIMIT_TIP_LAND
        LIMIT_HANDS:
            return LIMIT_TIP_HANDS
    return ""

## `{text, tone}`: the first state that matches --
## 1. the supply is below the draw (any kind): amber Falling, naming where the shortfall is;
## 2. the take under the draw AND (a hold crew short OR a named limit): red Falling, naming the limit;
## 3. a hold crew short, a refill crew short that has some heads, or a kit limit below target: amber
##    Refilling slowly;
## 4. a refill wanted with no refill heads: amber Holding;
## 5. on hand has reached the target: At target;
## 6. else green Refilling.
static func state_of(order: Dictionary, item_names: Dictionary = {}) -> Dictionary:
    var kind := String(order.get("kind", ""))
    var draw := float(order.get("draw", 0.0))
    var sustainable := float(order.get("sustainable", 0.0))
    if sustainable < draw:
        var why := String(SUPPLY_SHORT_WORDS.get(kind, SUPPLY_SHORT_MATERIAL_WORDS))
        return {"text": STATE_FALLING_SUPPLY_FORMAT % ["%.1f" % (draw - sustainable), why],
            "tone": TONE_WARN}
    var short_hold := hold_short(order)
    if is_falling(order):
        var phrase := limit_phrase(order, item_names)
        if phrase != "":
            return {"text": STATE_FALLING_LIMIT_FORMAT % phrase, "tone": TONE_BAD,
                "tip": limit_tip(order, item_names)}
        if short_hold == 0:
            return {"text": STATE_FALLING_BARE, "tone": TONE_BAD, "tip": limit_tip(order, item_names)}
        return {"text": STATE_FALLING_HOLD_FORMAT % hands(short_hold), "tone": TONE_BAD}
    var wanted := int(order.get("refill_wanted", 0))
    var heads := int(order.get("refill_heads", 0))
    var short_refill := refill_short(order)
    var holding := wanted > 0 and heads == 0 and short_hold == 0
    if short_hold > 0 or (short_refill > 0 and heads > 0) or holding or is_limit_held(order):
        return _refill_short_state(order, kind, item_names, holding, short_hold, short_refill, wanted)
    if float(order.get("on_hand", 0.0)) >= float(order.get("target", 0)):
        return {"text": STATE_AT_TARGET, "tone": TONE_PLAIN}
    var eta := eta_turns(order)
    if eta < 0:
        return {"text": STATE_REFILL_FORMAT % target_text(order), "tone": TONE_OK}
    return {"text": STATE_REFILL_ETA_FORMAT % [target_text(order), turns(eta)], "tone": TONE_OK}

## The amber state of a refill held up, worded by the wire's `limit`. A hand count appears only where the
## limit IS hands (or a hold crew is short): under "land" `refill_wanted` is already capped at the band.
static func _refill_short_state(order: Dictionary, kind: String, item_names: Dictionary, holding: bool,
        short_hold: int, short_refill: int, wanted: int) -> Dictionary:
    var limit := String(order.get(LIMIT_KEY, LIMIT_NONE))
    match limit:
        LIMIT_KIT:
            var phrase := limit_phrase(order, item_names)
            if phrase != "":
                var noun := phrase.trim_prefix(KIT_SHORT_PHRASE_FORMAT % "")
                return {"text": (STATE_HOLDING_KIT_FORMAT if holding else STATE_SLOW_KIT_FORMAT) % noun,
                    "tone": TONE_WARN, "tip": limit_tip(order, item_names)}
        LIMIT_LAND:
            var why := limit_phrase(order, item_names)
            return {"text": (STATE_HOLDING_LAND_FORMAT if holding else STATE_SLOW_LAND_FORMAT) % why,
                "tone": TONE_WARN, "tip": LIMIT_TIP_LAND}
        LIMIT_HANDS:
            var text := (STATE_HOLDING_FORMAT % wanted) if holding \
                else STATE_SLOW_FORMAT % hands(short_hold + short_refill)
            return {"text": text, "tone": TONE_WARN, "tip": LIMIT_TIP_HANDS}
    # Nothing named: a short hold crew is still hands; otherwise there is no shortfall phrase.
    if short_hold > 0:
        return {"text": STATE_SLOW_FORMAT % hands(short_hold + short_refill), "tone": TONE_WARN}
    return {"text": STATE_HOLDING_BARE if holding else STATE_SLOW_BARE, "tone": TONE_WARN}

## The kit item the order is held up on, lower-cased in the roster's words (`""` unless `limit` is "kit").
static func kit_item_name(order: Dictionary, item_names: Dictionary) -> String:
    if String(order.get(LIMIT_KEY, LIMIT_NONE)) != LIMIT_KIT:
        return ""
    var id := String(order.get(LIMIT_ITEM_KEY, ""))
    var named := String(item_names.get(id, "")).strip_edges().to_lower()
    return named if named != "" else id.replace("_", " ")

## `1 sled` / `2 baskets`: the roster names an item as it likes (`Sled`, `Baskets`), so the noun is made to
## agree with the count.
static func kit_noun(order: Dictionary, item_names: Dictionary, count: int) -> String:
    var name := kit_item_name(order, item_names)
    if name == "":
        return ""
    if count == 1 and name.ends_with("s") and not name.ends_with("ss"):
        name = name.substr(0, name.length() - 1)
    elif count != 1 and not name.ends_with("s"):
        name += "s"
    return KIT_ITEM_FORMAT % [count, name]

## `Food`, `Food and Wood`, `Food, Stone and Wood`.
static func join_names(names: Array) -> String:
    if names.size() <= 1:
        return "" if names.is_empty() else String(names[0])
    var head := NAMES_SEPARATOR.join(names.slice(0, names.size() - 1))
    return head + NAMES_AND + String(names[names.size() - 1])

## The summary as data: `{cells, tip, alert, alert_tone, takes, total}`. `cells` is the `56 / 80` pair (`StoreCellIcons` cell shape);
## `tip` splits the working-age hands (`56 on the elders' orders, 24 on yours, 3 idle`, a part of 0 dropped); `alert` is the hover of
## the warning mark, `""` while no order waits or falls (`alert_tone` is its colour's tone). **`yours`** is the working-age hands on
## neither the orders nor idle nor a part the panel names itself (`roles`, `homeward`: its own `Roles` and `Walking home`), so the
## parts always sum to the working-age count and nothing but the player's own work is called theirs.
static func summary_of(band: Dictionary, orders: Array, item_names: Dictionary = {}, idle: int = 0, named: Dictionary = {}) -> Dictionary:
    var takes := 0
    var falling: Array = []
    var waiting: Array = []
    var falling_reasons: Array = []
    var waiting_reasons: Array = []
    for order in chief_orders(orders):
        takes += crew_of(order)
        var order_label := order_name(String(order.get("kind", "")))
        var phrase := limit_phrase(order, item_names)
        if is_falling(order) and float(order.get("sustainable", 0.0)) >= float(order.get("draw", 0.0)):
            falling.append(order_label)
            falling_reasons.append(phrase)
        if hold_short(order) > 0 or refill_short(order) > 0 or is_limit_held(order):
            waiting.append(order_label)
            waiting_reasons.append(phrase)
    var total := int(band.get("working_age", 0))
    # THE PARTS PARTITION `working_age`. The orders' crews are the server's declared heads and the idle / named counts are the panel's
    # own tally of the roster, so over-allocated data would sum past the band: the trusted tallies (idle, then the named parts) keep
    # their hands and the orders' declared crew gives way, so the hover never adds up to more people than the band has.
    var left := total
    var idle_part := mini(idle, left)
    left -= idle_part
    var named_parts: Dictionary = {}
    for word in named:
        var named_part := mini(int(named[word]), left)
        named_parts[word] = named_part
        left -= named_part
    takes = mini(takes, left)
    left -= takes
    var yours := left
    var parts: Array[String] = []
    if takes > 0:
        parts.append(SUMMARY_TIP_ORDERS_FORMAT % [takes, possessive_lower(band)])
    if yours > 0:
        parts.append(SUMMARY_TIP_YOURS_FORMAT % yours)
    for word in named_parts:
        if int(named_parts[word]) > 0:
            var part_word := String(word).to_lower()
            parts.append((SUMMARY_TIP_JOB_PART_FORMAT if part_word in SUMMARY_TIP_JOB_PARTS \
                else SUMMARY_TIP_PART_FORMAT) % [int(named_parts[word]), part_word])
    if idle_part > 0:
        parts.append(SUMMARY_TIP_IDLE_FORMAT % idle_part)
    var alert := ""
    var tone := TONE_PLAIN
    if not falling.is_empty():
        alert = _summary_warning(falling, falling_reasons, SUMMARY_DOWN_HANDS_FORMAT,
            SUMMARY_DOWN_REASON_FORMAT, SUMMARY_DOWN_FORMAT, SUMMARY_ARE_ONE, SUMMARY_ARE_MANY)
        tone = TONE_BAD
    elif not waiting.is_empty():
        alert = _summary_warning(waiting, waiting_reasons, SUMMARY_WAIT_HANDS_FORMAT,
            SUMMARY_WAIT_REASON_FORMAT, SUMMARY_WAIT_FORMAT, SUMMARY_WAIT_ONE, SUMMARY_WAIT_MANY)
        tone = TONE_WARN
    var cells := [{"slot": "orders", "text": SUMMARY_NUMBER_FORMAT % [takes, total], "icon": SUMMARY_ICON_PEOPLE,
        "ink": HudStyle.INK_DIM, "tip": SUMMARY_TIP_JOIN.join(parts)}]
    return {"cells": cells, "tip": SUMMARY_TIP_JOIN.join(parts), "alert": alert, "alert_tone": tone, "takes": takes, "total": total,
        "parts": takes + yours + idle_part + _sum_of(named_parts)}

## The sum of a `{word: count}` dictionary's counts.
static func _sum_of(counts: Dictionary) -> int:
    var sum := 0
    for word in counts:
        sum += int(counts[word])
    return sum

## One summary warning. Every order's reason empty -> the hands wording (`hands_format`). Every reason
## present and one order -> `Food is running down — short 7 baskets`. Several orders, or a mix of hands
## and limit orders -> the bare `Food and Stone are running down`, which names no cause at all.
static func _summary_warning(names: Array, reasons: Array, hands_format: String, reason_format: String,
        bare_format: String, one_verb: String, many_verb: String) -> String:
    var verb := one_verb if names.size() == 1 else many_verb
    var any_reason := false
    var all_reason := true
    for reason in reasons:
        if String(reason) != "":
            any_reason = true
        else:
            all_reason = false
    if not any_reason:
        return hands_format % [join_names(names), verb]
    if names.size() == 1 and all_reason:
        return reason_format % [join_names(names), verb, String(reasons[0])]
    return bare_format % [join_names(names), verb]

static func tone_color(tone: StringName) -> Color:
    match tone:
        TONE_BAD:
            return HudStyle.DANGER
        TONE_WARN:
            return HudStyle.WARN
        TONE_OK:
            return HudStyle.HEALTHY
    return HudStyle.INK_DIM

# ---- Rows: what a labor row brings in --------------------------------------------------------------

## What a row brings in of an order's product, per turn, as `BandOrderState.take` sums it: food at its
## steady income (`food_of`), the rest at last turn's landing. `row` is a wire labor assignment dict.
static func product_of(row: Dictionary, kind: String) -> float:
    match kind:
        KIND_FOOD:
            return food_of(row)
        KIND_FODDER:
            return float(row.get("fodder_yield", 0.0))
    for entry in row.get("material_yield", []):
        if entry is Dictionary and String((entry as Dictionary).get("material_id", "")) == kind:
            return float((entry as Dictionary).get("amount", 0.0))
    return 0.0

## A row's steady food income a turn, the sim's `LaborAllocation::steady_food`: a need row reads its
## herd's sustainable rate; a row with a crew or a party out reads its realized rate less what spoils
## uneaten; any other row pays only its standing yield (milk and eggs).
static func food_of(row: Dictionary) -> float:
    if bool(row.get(ROW_NEED_KEY, false)):
        return float(row.get(ROW_SUSTAINABLE_YIELD_KEY, 0.0))
    var crew := int(row.get(SourceForecast.ASSIGNMENT_PARTY_WORKERS_KEY, 0))
    for key in ROW_STAFFED_KEYS:
        crew += int(row.get(key, 0))
    if crew > 0:
        return float(row.get(ROW_REALIZED_YIELD_KEY, 0.0)) \
            * (1.0 - float(row.get(ROW_EATEN_SHORTFALL_KEY, 0.0)))
    return float(row.get(ROW_STANDING_YIELD_KEY, 0.0))

## The band's store of one material (`material_store` rows).
static func store_amount(band: Dictionary, material: String) -> float:
    var total := 0.0
    for entry in band.get("material_store", []):
        if entry is Dictionary and String((entry as Dictionary).get("material_id", "")) == material:
            total += float((entry as Dictionary).get("amount", 0.0))
    return total

## `Hide · 14 on hand` + `+0.4 a turn from hunting` rows for the by-products on hand or gained this
## turn, in the vocabulary's fixed order. Each `{material, icon, left, right}`.
static func by_product_rows(band: Dictionary) -> Array:
    var rows: Array = []
    for material in BY_PRODUCTS:
        var on_hand := store_amount(band, material)
        var gain := 0.0
        for row in band.get("labor_assignments", []):
            if row is Dictionary:
                gain += product_of(row as Dictionary, material)
        if on_hand <= 0.0 and gain <= 0.0:
            continue
        var right := ""
        if gain > 0.0:
            right = BY_PRODUCT_GAIN_FORMAT % [gain, String(BY_PRODUCT_SOURCE.get(material, ""))]
        rows.append({"material": material, "icon": String(BY_PRODUCT_ICONS.get(material, "")),
            "left": BY_PRODUCT_ON_HAND_FORMAT % [String(BY_PRODUCT_NAMES.get(material, material)),
                str(int(roundf(on_hand)))],
            "right": right})
    return rows
