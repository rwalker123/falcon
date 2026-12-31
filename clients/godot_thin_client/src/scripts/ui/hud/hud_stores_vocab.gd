class_name HudStoresVocab

## **THE STORES TAB AND THE SUPPLY SHEET'S WORDS, SIZES AND READERS** (Logistics L1, #1075). A leaf: it reads
## nothing but the dicts it is handed (`store_rows`, `open_asks`, `pooling_links` on a band). The player-facing copy follows `docs/plan_logistics.md`: one word per thing, the same label on
## every screen -- the row's status word, the orb's sentence and the sheet's head all say "short", "hungry", "kept up".

# ---- The wire ---------------------------------------------------------------------------------------

const KEY_ROWS := "store_rows"
const KEY_ASKS := "open_asks"
const KEY_LINKS := "pooling_links"

## `StoreRowState.status`, in the schema's order.
const STATUS_HUNGRY := 0
const STATUS_SHORT := 1
const STATUS_BELOW_GOAL := 2
const STATUS_SPARE := 3
const STATUS_UNUSED := 4
const STATUS_FALLING := 5
const STATUS_KEPT_UP := 6
## Fodder only a tamed, unpenned herd wants: it grows bigger with it and never starves without it. Quiet, never short.
const STATUS_HELPS_GROWTH := 7

## `StoreRowState.urgency`: the asker's rung, which picks which `give_*` a giver answers at.
const URGENCY_HUNGRY := 0
const URGENCY_SLIPPING := 1
const URGENCY_ROUTINE := 2

## `StoreRowState.group`.
const GROUP_FOOD := "food"
const GROUP_MATERIAL := "material"
const GROUP_KIT := "kit"
const GROUP_ORDER: Array[String] = [GROUP_FOOD, GROUP_MATERIAL, GROUP_KIT]
const GROUP_TITLES := {GROUP_FOOD: "FOOD AND FODDER", GROUP_MATERIAL: "MATERIALS", GROUP_KIT: "KIT"}
const SHORT_TITLE := "SHORT"

## `StoreRowState.runout` when the stock never runs out.
const NO_RUNOUT := -1.0
## `OpenAskState.snoozed_until` when the ask is not snoozed.
const NOT_SNOOZED := -1

## **THE WIRE'S NAME FOR THE LARDER IS `provisions`** (group `food`); the player is only ever told "food". `good_label` makes that
## one translation, so Stores, the Supply sheet, the orb and the event dock all say "food", and the verbs still send `provisions`.
const GOOD_FOOD := HudConst.STORE_ITEM_PROVISIONS
const GOOD_FOOD_LABEL := "food"
const GOOD_FODDER := "fodder"

# ---- The zone, the head and the legend --------------------------------------------------------------

const ZONE_TAB := "Stores"
## The `HudSprites` mark the tab draws above its word.
const ZONE_MARK := "granary"
const HEAD_TITLE := "STORES"
## The head's summary: only the parts that are not zero, joined; `all N kept up` when nothing is short or below goal.
const SUMMARY_SHORT_FORMAT := "%d short"
const SUMMARY_BELOW_FORMAT := "%d below goal"
const SUMMARY_KEPT_FORMAT := "%d kept up"
## Only filling rows remain (nothing short, below goal or kept up): `3 filling`.
const SUMMARY_FILLING_FORMAT := "%d filling"
const SUMMARY_JOIN := " · "
const SUMMARY_ALL_FORMAT := "all %d kept up"
const SEND_PADDING_V := 2
const SEND_BUTTON := "Send…"
const SEND_TIP := "Send what this band can spare to another of your bands"
const EMPTY_LINE := "This band holds nothing yet."

# ---- Row ----------------------------------------------------------------------------------------------

const ROW_HEIGHT := 30.0
const ROW_SEPARATION := 3.0
const ROW_PADDING := 4
const ROW_CELL_GAP := 6
const CHEVRON_WIDTH := 12.0
## The name column is one width for the whole tab: the widest drawn title, held between these two. The max fits every item and
## material name in the game's config (a preview check reads them); a name is never cut.
const NAME_WIDTH_MIN := 56.0
const NAME_WIDTH_MAX := 122.0
## The good's art, drawn square; a good with no art draws a faint dot of this fraction of that, so the names still line up.
const ICON_SIZE := 16.0
const NO_ART_DOT_FRACTION := 0.3
const NO_ART_DOT_ALPHA := 0.35
const BAR_WIDTH := 90.0
## Where the row runs out of room the BAR gives, down to this; the name, the figures and the status word never do.
const BAR_MIN_WIDTH := 16.0
const BAR_HEIGHT := 8.0
const BAR_CORNER := 2
## The trend arrow after the figure: shown when the forecast stands at least this many units off the stock.
const TREND_MIN_UNITS := 1.0
const TREND_HALF_WIDTH := 3.5
const TREND_HEIGHT := 6.0
const TREND_GAP := 4.0
const STATUS_WIDTH := 96.0
const ROW_FONT_SIZE := 12
const SMALL_FONT_SIZE := 11
const HEAD_FONT_SIZE := 11
const HEAD_SUMMARY_FONT_SIZE := 11
const CHEVRON := "›"

## The goal line / draggable handle: a bar-tall tick, widened into a grip on a leader band's row.
const GOAL_LINE_WIDTH := 2.0
const GOAL_HANDLE_WIDTH := 6.0
const GOAL_HANDLE_OVERHANG := 3.0
const HANDS_TICK_WIDTH := 2.0
## A mark answers the pointer this far either side of its drawn width, so it is easy to hit.
const MARK_HIT_SLOP := 4.0
## The bar's lit state while dragged or focused.
const GRIP_LIT := Color("e9e3d6")

## The fixed bar scale on a leader band's row (units): the handle's room while it is dragged, so the
## bar does not rescale under the pointer. Food/fodder in turns of use, a material in units, kit in
## multiples of the hands that carry it.
const SCALE_FOOD_TURNS := 30.0
const SCALE_MATERIAL_MIN_UNITS := 60.0
const SCALE_MATERIAL_TURNS := 30.0
const SCALE_KIT_HANDS_FACTOR := 2.0
const SCALE_KIT_MIN_UNITS := 4.0
## A chiefless row's scale: room for the hands' line and the forecast.
const SCALE_CHIEFLESS_GOAL_FACTOR := 1.5
const SCALE_CHIEFLESS_USE_TURNS := 4.0
const SCALE_FLOOR := 1.0
## Arrow keys step the goal by one (turns or units); Shift by this many.
const KEY_STEP := 1
const KEY_STEP_SHIFT := 5
const GOAL_MIN := 1
const KIT_GOAL_MIN := 0

# ---- Status words ---------------------------------------------------------------------------------------

const STATUS_HUNGRY_FORMAT := "hungry · short %d"
const STATUS_SHORT_FORMAT := "short %d"
const STATUS_BELOW_GOAL_TEXT := "below goal"
## A below-goal row whose forecast is rising: it is on its way up, so it reads calmly.
const STATUS_FILLING_TEXT := "filling"
const STATUS_SPARE_FORMAT := "spare %d"
const STATUS_UNUSED_FORMAT := "%d unused"
const STATUS_FALLING_FORMAT := "lasts %s"
const STATUS_HELPS_GROWTH_TEXT := "helps growth"
## `1 turn`, `3 turns`: every runout sentence says the turn count through `turns_phrase`.
const TURNS_ONE_FORMAT := "%d turn"
const TURNS_MANY_FORMAT := "%d turns"
const STATUS_KEPT_UP_TEXT := "kept up"
## The status gains what a neighbour is making (`short 3 · 2 being made`); the bare form is the fallback when
## the status cell is too narrow to hold both.
const STATUS_MAKING_JOIN_FORMAT := "%s · %s"
const MAKING_FORMAT := "%d being made"
## Units the band's OWN bench holds an order for: `short 2 · 2 ordered`. `being made` (a neighbour's bench) wins the column.
const ORDERED_FORMAT := "%d ordered"
const TIP_ORDERED_FORMAT := "%d ordered at the bench"
const TIP_ORDERED_WAIT_FORMAT := " · waiting: %s"
## The row keys `with_orders` adds: units on order, what a waiting order waits for, and a blocked order's own reason.
const KEY_ORDERED := "ordered"
const KEY_ORDERED_WAIT := "ordered_wait"
const KEY_ORDER_BLOCKED := "order_blocked"
## Stamped by `with_orders` on a good whose every craft-suggestion source is the militia's (#1077).
const KEY_MILITIA_ONLY := "militia_only"
const KEEP_TURNS_FORMAT := "keep %d turns · %d %s"
const KEEP_UNITS_FORMAT := "keep %d %s"
const KEEP_KIT_FORMAT := "keep %d · %d carried"
const MOVED_IN_FORMAT := "+%d from %s"
const MOVED_OUT_FORMAT := "−%d to %s"
const MOVED_MORE_FORMAT := "+%d more"
## **A QUEUED MOVE, said at once** (#1079): the viewer's own `supply_move` / `supply_fill` land when the turn ends, and until then
## the wire carries them as `coming` (to the receiver) and `leaving` (from the giver). `short`, `status` and `give_*` stay gross on
## the wire; every reader here nets them through `still_short` / `give_at` / `free_stock`.
const COMING_FORMAT := "%d coming"
const LEAVING_FORMAT := "%d leaving"
const TIP_COMING_FORMAT := "%d coming from your other bands. It arrives when the turn ends."
const TIP_LEAVING_FORMAT := "%d leaving for your other bands. It goes when the turn ends."

# ---- The line the event dock echoes for a logistics order ---------------------------------------------------
## `SupplyController` adds the NAMES it resolves to the payload under these keys; `supply_message` reads them, and a payload
## without them still gets a sentence (the `*_FALLBACK` words) because the order sends either way.
const KEY_FROM_NAME := "from_name"
const KEY_TO_NAME := "to_name"
const KEY_BAND_NAME := "band_name"
## The good as the sentence wants it: counted for a move ("1 bone"), the plural noun elsewhere ("spears").
const KEY_GOOD_NAME := "good_name"
const BAND_NAME_FALLBACK := "a band"
const GOOD_NAME_FALLBACK := "goods"
const MOVE_MESSAGE_FORMAT := "Moving %s from %s to %s"
const FILL_GOOD_MESSAGE_FORMAT := "Filling %s's %s"
const FILL_ALL_MESSAGE_FORMAT := "Filling %s's needs"
const NOT_NOW_MESSAGE_FORMAT := "Told %s not now: %s"
const GOAL_TURNS_MESSAGE_FORMAT := "%s's goal for %s is now %d turns"
const GOAL_UNITS_MESSAGE_FORMAT := "%s's goal for %s is now %d"

## The short line the event dock echoes for one logistics payload (`Main.format_supply_command`), or `""` for an unknown verb.
static func supply_message(payload: Dictionary) -> String:
    var good_name := String(payload.get(KEY_GOOD_NAME, GOOD_NAME_FALLBACK))
    var band_name := String(payload.get(KEY_BAND_NAME, BAND_NAME_FALLBACK))
    match String(payload.get("verb", "")):
        "supply_move":
            if payload.has(KEY_STORE):
                return FETCH_MESSAGE_FORMAT % [good_name, String(payload.get(KEY_FROM_NAME, STORE_KIND_FALLBACK)),
                    String(payload.get(KEY_TO_NAME, BAND_NAME_FALLBACK))]
            return MOVE_MESSAGE_FORMAT % [good_name, String(payload.get(KEY_FROM_NAME, BAND_NAME_FALLBACK)),
                String(payload.get(KEY_TO_NAME, BAND_NAME_FALLBACK))]
        "supply_fill":
            var to_name := String(payload.get(KEY_TO_NAME, BAND_NAME_FALLBACK))
            if String(payload.get("good", "")).strip_edges() == "":
                return FILL_ALL_MESSAGE_FORMAT % to_name
            return FILL_GOOD_MESSAGE_FORMAT % [to_name, good_name]
        "supply_not_now":
            return NOT_NOW_MESSAGE_FORMAT % [String(payload.get(KEY_TO_NAME, BAND_NAME_FALLBACK)), good_name]
        STORE_GOAL_VERB:
            var store_name := String(payload.get(KEY_BAND_NAME, STORE_GOAL_FALLBACK_NAME))
            if bool(payload.get(KEY_GOAL_CLEAR, false)):
                return GOAL_CLEAR_MESSAGE_FORMAT % [store_name, good_name]
            return GOAL_MESSAGE_FORMAT % [store_name, good_name, goal_words(int(payload.get(KEY_GOAL_VALUE, GOAL_UNSET)))]
        "band_goal":
            var good := String(payload.get("good", "")).strip_edges()
            var value := maxi(int(payload.get("value", 0)), 0)
            var in_turns := good == GOOD_FOOD or good == GOOD_FODDER
            return (GOAL_TURNS_MESSAGE_FORMAT if in_turns else GOAL_UNITS_MESSAGE_FORMAT) % [band_name, good_name, value]
    return ""

# ---- Tooltips ---------------------------------------------------------------------------------------------

const TIP_HAVE_FORMAT := "%s — has %d"
const TIP_USE_FORMAT := " · uses %.1f a turn"
const TIP_NET_FORMAT := " · %s%.1f a turn"
const TIP_GOAL_FORMAT := " · goal %d"
const TIP_HANDS_FORMAT := " · %d hands carry it"
const TIP_SHORT_FORMAT := " · short %d"
const TIP_RUNOUT_FORMAT := " · runs out in %s"
const TIP_OUT_TEXT := " · none left"
## A tamed herd's fodder: `use` a turn, rounded up.
const TIP_HELPS_GROWTH_FORMAT := "Your tamed herds won't starve without it. %d a turn would let them grow bigger."
const TIP_SPARE_FORMAT := " · %d to spare"
const TIP_PEOPLE_FORMAT := " · %d people go without"
## The same line where the shortage is the militia's alone (a weapon each): no work goes without a tool.
const TIP_MILITIA_FORMAT := " · %d of the militia go without"
## Each sentence below opens its own tooltip line, after the figures above.
const TIP_LINE_JOIN := "\n"
## A neighbour's bench is making `making` units for this band (`StoreRowState.making`, `maker_band`).
const TIP_MAKING_FORMAT := "%s is making %d for this band."
## Materials the band's lined-up orders and builds will still draw (`committed`), rounded up.
const TIP_COMMITTED_FORMAT := "%d more needed to finish what is lined up."
## Over a leader row's goal handle: the goal in the row's own words (turns of use for food and fodder), and how to change it.
const HANDLE_TURNS_TIP_FORMAT := "Goal: %d turns of %s. Drag to change."
const HANDLE_UNITS_TIP_FORMAT := "Goal: %d %s. Drag to change."
## Over a kit row's hands tick: `hands` is the units of the kit the band's workers need.
const HANDS_TIP_FORMAT := "Your workers need %d %s."

# ---- The sheet -------------------------------------------------------------------------------------------

const SHEET_WIDTH := 620.0
const SHEET_HEIGHT := 556.0
const SHEET_LEFT_WIDTH := 190.0
const SHEET_TITLE_SUPPLY_FORMAT := "Supply · %s"
const SHEET_TITLE_SEND_FORMAT := "Send · %s"
const LEFT_SHORT_HEAD := "SHORT OF"
## The left list's head when no good is short (only the one the player opened is listed).
const LEFT_GOOD_HEAD := "GOOD"
const LEFT_SPARE_HEAD := "CAN SPARE"
const TAKE_HEAD_FORMAT := "TAKE %s FROM"
const SEND_HEAD_FORMAT := "SEND %s TO"
const HEAD_HUNGRY_FORMAT := "%s is short of %d %s · hungry next turn"
const HEAD_SHORT_FORMAT := "%s is short of %d %s · runs out in %s"
const HEAD_SHORT_OUT_FORMAT := "%s is short of %d %s · none left"
const HEAD_SHORT_NO_RUNOUT_FORMAT := "%s is short of %d %s"
const HEAD_COVERED_FORMAT := "%s is not short of %s"
## A good below its goal but not short: `Lowfen is 77 food below its goal`.
const HEAD_BELOW_FORMAT := "%s is %d %s below its goal"
const HEAD_SEND_FORMAT := "%s can spare %d %s"
const OUT_OF_REACH_ONE := "1 more band is out of reach"
const OUT_OF_REACH_MANY := "%d more bands are out of reach"
const NO_GIVERS := "None of your bands in reach has any to give."
const NO_TAKERS := "None of your bands in reach is short of it."
const NOTHING_SHORT := "Nothing is short."
const NOTHING_TO_SPARE := "Nothing to spare."
const GIVER_STOCK_FORMAT := "Has %d · can give %d without going short"
const GIVER_STOCK_CHIEF_FORMAT := "Gives up to %d while %s is going %s"
const GIVER_LEAVES_FORMAT := "Leaves %d short"
const TAKER_SHORT_FORMAT := "Short %d · has %d"
const URGENCY_WORD_HUNGRY := "hungry"
const URGENCY_WORD_SHORT := "short"
const CHIEF_MARK := "♛"
const CHIEF_TIP := "Has a leader: gives only what is above its goal"
const FILL_GOOD_FORMAT := "Fill %s"
const FILL_ALL := "Fill every need"
const FILL_NO_GIVER_FORMAT := "No band in reach has %s to give."
## `Fill <good>` greyed because nothing is wanted: `Lowfen needs no food.`
const FILL_NOT_NEEDED_FORMAT := "%s needs no %s."
const FILL_NO_TAKER_FORMAT := "No band in reach needs %s."
const FILL_ALL_NO_GIVER := "No band in reach has anything to give."
const FILL_ALL_NO_TAKER := "No band in reach needs what you can spare."
const MOVE_FORMAT := "Move %d"
const MOVE_ASK_FORMAT := "Move %d · ask %d"
const CLOSE_GLYPH := "✕"
const CLOSE_TIP := "Close (Esc)"
const STEP_SHIFT := 10
const TITLE_FONT_SIZE := 15
const BODY_FONT_SIZE := 12
const SHEET_PADDING := 14
const SHEET_SEPARATION := 8
const SHEET_RADIUS := 6
const NEED_ROW_HEIGHT := 32.0
const NEED_BAR_WIDTH := 56.0
const SCRIM_COLOR := Color(0, 0, 0, 0.45)
const GIVER_ROW_HEIGHT := 56.0

# ---- The orb ---------------------------------------------------------------------------------------------

const ORB_HUNGRY_FORMAT := "%s goes hungry next turn"
const ORB_RUNS_OUT_FORMAT := "%s runs out of %s in %s"
const ORB_OUT_FORMAT := "%s is out of %s"
const ORB_KIT_SHORT_FORMAT := "%s is short of %s"
const ORB_SUB_FORMAT := "Short %d %s"
## The sim's own reason for the worst short good, said when neither button shows (the Production overlay's words).
const ORB_SUB_REASON_FORMAT := " · %s"
const ORB_CRAFT_BUTTON := "Craft ›"
## The button when it acts on a good other than the headline: `Craft baskets ›`.
const ORB_CRAFT_NAMED_FORMAT := "Craft %s ›"
const ORB_SUPPLY_NAMED_FORMAT := "Supply %s ›"
const ORB_SUB_MORE_FORMAT := " · +%d more"
## The subject and verb (`Mara asks`, `The elders ask`: `HudOrdersVocab.who_verb`), then what is asked.
const ORB_ASK_VERB := "asks"
const ORB_ASK_ONE_FORMAT := "%s for %d %s"
const ORB_ASK_MANY_FORMAT := "%s for %d goods"
const ORB_ASK_SUB_HUNGRY_FORMAT := "%s · %s goes hungry next turn"
const ORB_ASK_SUB_RUNOUT_FORMAT := "%s · %s runs out in %s"
const ORB_ASK_SUB_OUT_FORMAT := "%s · out of %s"
const ORB_ASK_SUB_NO_RUNOUT_FORMAT := "%s · short of %s"
const ORB_SUPPLY_BUTTON := "Supply ›"
const ORB_NOT_NOW_BUTTON := "Not now"
const ORB_NOT_NOW_TIP := "Ask again in a few turns"
const ORB_CHOOSE_BUTTON := "Supply…"
const ORB_GIVE_FORMAT := "Give from %s"
## The key a supply row carries its block under (`{goods, actions}`), read by the orb without knowing what a supply is.
const ORB_SUPPLY_KEY := "supply"
## The orb's extra goods: `{texture, tip}` each (`texture` null when the good has no art).
const ORB_GOOD_TEXTURE := "texture"
const ORB_GOOD_TIP := "tip"
const KIND_SHORT := "supply_short"
const KIND_ASK := "supply_ask"

# ---- Reading a band ---------------------------------------------------------------------------------------

## `store_rows`, or `[]`.
static func rows_of(band: Dictionary) -> Array:
    var rows: Variant = band.get(KEY_ROWS, [])
    return rows as Array if rows is Array else []

static func row_of(band: Dictionary, good: String) -> Dictionary:
    for row in rows_of(band):
        if String((row as Dictionary).get("good", "")) == good:
            return row as Dictionary
    return {}

## Units the viewer's own queued moves will bring this band when the turn ends (0 once it has resolved).
static func coming_of(row: Dictionary) -> int:
    return int(row.get("coming", 0))

## Units the viewer's own queued moves will take from this band when the turn ends.
static func leaving_of(row: Dictionary) -> int:
    return int(row.get("leaving", 0))

## **WHAT IS STILL SHORT** once the queued moves land: `max(short - coming, 0)`. The ONE figure every reader of `short` takes (the
## orb, the Stores groups, the tab badge, the summary, the sheet), so none of them can disagree about a covered good.
static func still_short(row: Dictionary) -> int:
    return maxi(int(row.get("short", 0)) - coming_of(row), 0)

## The shortage with the band's own bench left out (`short_before_bench`; the wire's `short` is already net of what that bench
## finishes within the horizon). Never below `short`, so a row from a server that does not send it reads as `short`.
static func short_before_bench(row: Dictionary) -> int:
    return maxi(int(row.get("short_before_bench", 0)), int(row.get("short", 0)))

## The figure a row with units on order shows: the shortage before the bench less the queued moves, so `short 5 · 3 ordered`
## and never `short 2 · 3 ordered`. A row with no order, or whose order is blocked, shows `still_short`.
static func shown_short(row: Dictionary) -> int:
    if ordered_of(row) <= 0 or row.has(KEY_ORDER_BLOCKED):
        return still_short(row)
    return maxi(short_before_bench(row) - coming_of(row), 0)

## Short or hungry on the wire, but the queued moves bring all of it. A row the band neither holds nor wants (`coming` only)
## carries the schema's default status 0 (`STATUS_HUNGRY`) and no `short`, which reads here as covered, never as hungry.
static func is_covered(row: Dictionary) -> bool:
    var status := int(row.get("status", STATUS_KEPT_UP))
    return (status == STATUS_HUNGRY or status == STATUS_SHORT) and coming_of(row) > 0 and still_short(row) == 0

static func is_short(row: Dictionary) -> bool:
    var status := int(row.get("status", STATUS_KEPT_UP))
    return (status == STATUS_HUNGRY or status == STATUS_SHORT) and not is_covered(row)

static func is_hungry(row: Dictionary) -> bool:
    return int(row.get("status", STATUS_KEPT_UP)) == STATUS_HUNGRY and not is_covered(row)

## `1 turn` / `3 turns`.
static func turns_phrase(turns: int) -> String:
    return TURNS_ONE_FORMAT % turns if turns == 1 else TURNS_MANY_FORMAT % turns

## Food, fodder or a material with nothing left: stock below one unit, or a runout that rounds to 0 turns. Said as `out of`, never `in 0 turns`.
## Kit, a material its lined-up orders and builds still need, and one with no steady use read `is short of` instead.
static func is_out(row: Dictionary) -> bool:
    if row.is_empty() or is_kit(row) or is_committed(row):
        return false
    var runout := float(row.get("runout", NO_RUNOUT))
    if runout < 0.0 and not is_turns_good(String(row.get("good", ""))):
        return false
    return int(floorf(float(row.get("stock", 0.0)))) <= 0 or (runout >= 0.0 and int(ceilf(runout)) <= 0)

## Fodder only a tamed, unpenned herd wants: quiet, in its group, in no count.
static func is_helps_growth(row: Dictionary) -> bool:
    return int(row.get("status", STATUS_KEPT_UP)) == STATUS_HELPS_GROWTH

## **ONE PREDICATE FOR EVERY READER OF `turns_of_fodder`**: the band's fodder row says `helps growth`, so the only fodder eater is a
## tamed herd with no pen and nothing starves. A band with no store rows (another people's, an old fixture) is never this.
static func fodder_only_helps_growth(band: Dictionary) -> bool:
    var row := row_of(band, GOOD_FODDER)
    return not row.is_empty() and is_helps_growth(row)

## The Stores sentence for that row, said where the Fodder vitals row hovers: `20 a turn would let them grow bigger`.
static func helps_growth_sentence(band: Dictionary) -> String:
    return TIP_HELPS_GROWTH_FORMAT % int(ceilf(float(row_of(band, GOOD_FODDER).get("use", 0.0))))

## How many of a partition's drawn rows are `helps growth` (the head's counts leave them out).
static func helps_growth_count(parts: Dictionary) -> int:
    var count := 0
    for group in (parts["groups"] as Dictionary).values():
        for row in group as Array:
            if is_helps_growth(row as Dictionary):
                count += 1
    return count

## What a giver holds that no queued move has already claimed.
static func free_stock(row: Dictionary) -> int:
    return maxi(int(floorf(float(row.get("stock", 0.0)))) - leaving_of(row), 0)

static func is_kit(row: Dictionary) -> bool:
    return String(row.get("group", "")) == GROUP_KIT

## Does the row's good have materials its lined-up orders and builds will still draw (`committed`)?
static func is_committed(row: Dictionary) -> bool:
    return float(row.get("committed", 0.0)) > 0.0

static func is_turns_good(good: String) -> bool:
    return good == GOOD_FOOD or good == GOOD_FODDER

## A good with nothing to say: no stock, no use, no goal and no hands -- not drawn.
static func is_drawn(row: Dictionary) -> bool:
    return coming_of(row) > 0 or leaving_of(row) > 0 or float(row.get("stock", 0.0)) > 0.0 or float(row.get("use", 0.0)) > 0.0 \
        or float(row.get("goal", 0.0)) > 0.0 or float(row.get("hands", 0.0)) > 0.0

## Urgency order: hungry, then slipping, by how soon the stock runs out (never-running-out last).
static func short_less(a: Dictionary, b: Dictionary) -> bool:
    var ua := int(a.get("urgency", URGENCY_ROUTINE))
    var ub := int(b.get("urgency", URGENCY_ROUTINE))
    if ua != ub:
        return ua < ub
    var ra := float(a.get("runout", NO_RUNOUT))
    var rb := float(b.get("runout", NO_RUNOUT))
    ra = ra if ra >= 0.0 else INF
    rb = rb if rb >= 0.0 else INF
    if ra != rb:
        return ra < rb
    # Still level: the good more people go without, then the one more units short.
    var pa := float(a.get("people_without", 0.0))
    var pb := float(b.get("people_without", 0.0))
    if pa != pb:
        return pa > pb
    return still_short(a) > still_short(b)

## The band's short goods, most urgent first.
static func short_rows(band: Dictionary) -> Array:
    var out: Array = []
    for row in rows_of(band):
        if is_short(row as Dictionary):
            out.append(row)
    out.sort_custom(short_less)
    return out

static func short_count(band: Dictionary) -> int:
    return short_rows(band).size()

## `{short: [rows], groups: {group: [rows]}, drawn: n}`: SHORT first, then the rest by group.
static func partition(band: Dictionary) -> Dictionary:
    var short: Array = []
    var groups := {GROUP_FOOD: [], GROUP_MATERIAL: [], GROUP_KIT: []}
    var drawn := 0
    for row_variant in rows_of(band):
        var row: Dictionary = row_variant
        if not is_drawn(row):
            continue
        drawn += 1
        if is_short(row):
            short.append(row)
        else:
            var group := String(row.get("group", GROUP_MATERIAL))
            (groups.get(group, groups[GROUP_MATERIAL]) as Array).append(row)
    short.sort_custom(short_less)
    return {"short": short, "groups": groups, "drawn": drawn}

## A drawn row the band is below its goal on: `below goal` on the wire, and not one the queued moves already cover.
static func is_below_goal(row: Dictionary) -> bool:
    return int(row.get("status", STATUS_KEPT_UP)) == STATUS_BELOW_GOAL and not is_covered(row) and not is_filling(row)

## Below its goal and climbing: the forecast stands `TREND_MIN_UNITS` above the stock (`trend` > 0), so the row needs nothing
## from the player -- it reads `filling`, not `below goal`.
static func is_filling(row: Dictionary) -> bool:
    return int(row.get("status", STATUS_KEPT_UP)) == STATUS_BELOW_GOAL and not is_covered(row) and trend(row) > 0

## How many of a partition's DRAWN, not-short rows are filling.
static func filling_count(parts: Dictionary) -> int:
    var count := 0
    for group in (parts["groups"] as Dictionary).values():
        for row in group as Array:
            if is_filling(row as Dictionary):
                count += 1
    return count

## **HOW MUCH THE ROW STILL WANTS**, the one figure the Supply sheet's head, planned bar and fill read: what is still short when
## it is short; else what lifts it to its goal, `ceil(goal - stock) - coming`; else `0`.
static func wanted_of(row: Dictionary) -> int:
    if is_short(row):
        return still_short(row)
    return maxi(int(ceilf(float(row.get("goal", 0.0)) - float(row.get("stock", 0.0)))) - coming_of(row), 0)

## The order kind that holds a good: the larder's `provisions` is the `food` order, every other good is its own kind.
static func order_kind_of_good(good: String) -> String:
    return HudOrdersVocab.KIND_FOOD if good == GOOD_FOOD else good

## The inverse: the good whose row carries a kind's goal.
static func good_of_order_kind(kind: String) -> String:
    return GOOD_FOOD if kind == HudOrdersVocab.KIND_FOOD else kind

## How many of a partition's DRAWN, not-short rows are below goal.
static func below_goal_count(parts: Dictionary) -> int:
    var count := 0
    for group in (parts["groups"] as Dictionary).values():
        for row in group as Array:
            if is_below_goal(row as Dictionary):
                count += 1
    return count

## `2 short · 6 below goal · 9 kept up`, a zero part left out; a filling row is none of them. `all 17 kept up` only when every
## drawn row is kept up; `3 filling` when nothing else is left to say.
static func summary_text(drawn: int, short: int, below: int = 0, filling: int = 0) -> String:
    if short <= 0 and below <= 0 and filling <= 0:
        return SUMMARY_ALL_FORMAT % drawn if drawn > 0 else ""
    var parts: Array[String] = []
    if short > 0:
        parts.append(SUMMARY_SHORT_FORMAT % short)
    if below > 0:
        parts.append(SUMMARY_BELOW_FORMAT % below)
    var kept := drawn - short - below - filling
    if kept > 0:
        parts.append(SUMMARY_KEPT_FORMAT % kept)
    if parts.is_empty() and filling > 0:
        parts.append(SUMMARY_FILLING_FORMAT % filling)
    return SUMMARY_JOIN.join(parts)

## The summary's ink: the worst short row's colour, else amber while anything is below goal, else green.
static func summary_color(parts: Dictionary) -> Color:
    var short: Array = parts["short"]
    if not short.is_empty():
        return status_color(short[0])
    return HudStyle.WARN if below_goal_count(parts) > 0 else HudStyle.HEALTHY

## What a giver can give an asker at `urgency`, off the giver's own row.
static func give_at(row: Dictionary, urgency: int) -> int:
    var gross := int(row.get("give_routine", 0))
    match urgency:
        URGENCY_HUNGRY:
            gross = int(row.get("give_hungry", 0))
        URGENCY_SLIPPING:
            gross = int(row.get("give_slipping", 0))
    return maxi(gross - leaving_of(row), 0)

## How the goods are named: the roster's name for an item, else the id with spaces.
static func good_label(good: String, names: Dictionary = {}) -> String:
    if good == GOOD_FOOD:
        return GOOD_FOOD_LABEL
    if names.has(good):
        return String(names[good]).to_lower()
    return good.replace("_", " ")

## The count at which an item reads in the singular ("1 spear").
const SINGULAR_COUNT := 1
const COUNT_NAME_ONE := "one"
const COUNT_NAME_MANY := "many"

## A counted phrase's noun: the item's singular for one, its plural otherwise. A good with no entry (a material,
## food, fodder: a mass noun) keeps `good_label`.
static func count_label(good: String, count: int, names: Dictionary = {}, count_names: Dictionary = {}) -> String:
    if count_names.has(good):
        var entry: Dictionary = count_names[good]
        return String(entry[COUNT_NAME_ONE] if count == SINGULAR_COUNT else entry[COUNT_NAME_MANY])
    return good_label(good, names)

## An un-counted mention ("is short of spears"): the plural, else `good_label`.
static func many_label(good: String, names: Dictionary = {}, count_names: Dictionary = {}) -> String:
    if count_names.has(good):
        return String((count_names[good] as Dictionary)[COUNT_NAME_MANY])
    return good_label(good, names)

static func good_title(good: String, names: Dictionary = {}) -> String:
    var label := good_label(good, names)
    return label.substr(0, 1).to_upper() + label.substr(1)

## A status's ink: hungry red, short amber, kept up green, everything else dim.
static func status_color(row: Dictionary) -> Color:
    if is_covered(row):
        return HudStyle.HEALTHY
    if is_filling(row):
        return HudStyle.INK_DIM
    match int(row.get("status", STATUS_KEPT_UP)):
        STATUS_HUNGRY:
            return HudStyle.DANGER
        STATUS_SHORT:
            return HudStyle.WARN
        STATUS_BELOW_GOAL:
            return HudStyle.WARN
        STATUS_KEPT_UP:
            return HudStyle.HEALTHY
    return HudStyle.INK_DIM

## The status word (`status_text`) -- `spare N` carries `give_routine`, `lasts N turns` the runout.
static func status_text(row: Dictionary) -> String:
    if is_covered(row):
        return COMING_FORMAT % coming_of(row)
    if is_filling(row):
        return STATUS_FILLING_TEXT
    var short := shown_short(row)
    match int(row.get("status", STATUS_KEPT_UP)):
        STATUS_HUNGRY:
            return STATUS_HUNGRY_FORMAT % short
        STATUS_SHORT:
            return STATUS_SHORT_FORMAT % short
        STATUS_BELOW_GOAL:
            return STATUS_BELOW_GOAL_TEXT
        STATUS_SPARE:
            return STATUS_SPARE_FORMAT % int(row.get("give_routine", 0))
        STATUS_UNUSED:
            return STATUS_UNUSED_FORMAT % int(floorf(float(row.get("stock", 0.0))))
        STATUS_FALLING:
            return STATUS_FALLING_FORMAT % turns_phrase(int(floorf(float(row.get("runout", 0.0)))))
        STATUS_HELPS_GROWTH:
            return STATUS_HELPS_GROWTH_TEXT
    return STATUS_KEPT_UP_TEXT

## `keep 15 turns · 75 food` / `keep 35 hide` / `keep 9 · 7 carried`: the status while a handle is held.
static func keep_text(row: Dictionary, value: int, names: Dictionary = {}) -> String:
    var good := String(row.get("good", ""))
    if is_kit(row):
        return KEEP_KIT_FORMAT % [value, int(roundf(float(row.get("hands", 0.0))))]
    if is_turns_good(good):
        return KEEP_TURNS_FORMAT % [value, int(roundf(float(value) * float(row.get("use", 0.0)))),
            good_label(good, names)]
    return KEEP_UNITS_FORMAT % [value, good_label(good, names)]

## Units a neighbour's bench is making for the band (0 = nobody).
static func making_of(row: Dictionary) -> int:
    return int(row.get("making", 0))

## `2 being made`, or `""` when nobody is making any.
static func making_text(row: Dictionary) -> String:
    var making := making_of(row)
    return MAKING_FORMAT % making if making > 0 else ""

## Units the band's own bench is making of this row's good, off `with_orders`' stamp (0 where unstamped).
static func ordered_of(row: Dictionary) -> int:
    return int(row.get(KEY_ORDERED, 0))

## `2 ordered`, or `""` when the bench holds no order for it.
static func ordered_text(row: Dictionary) -> String:
    var ordered := ordered_of(row)
    return ORDERED_FORMAT % ordered if ordered > 0 else ""

## **STAMP EACH ROW WITH WHAT THE BAND'S OWN BENCH OWES OF IT** (`HudCraftingVocab.bench_owed`, the one reading): the band
## copied with `ordered` / `ordered_wait` / `order_blocked` on every row that has an order. Food and fodder are never ordered.
static func with_orders(band: Dictionary) -> Dictionary:
    var rows: Array = []
    for row_variant in rows_of(band):
        var row: Dictionary = (row_variant as Dictionary).duplicate()
        if String(row.get("group", "")) != GROUP_FOOD:
            var owed := HudCraftingVocab.bench_owed(band, String(row.get("good", "")))
            if int(owed["units"]) > 0:
                row[KEY_ORDERED] = int(owed["units"])
                row[KEY_ORDERED_WAIT] = String(owed["wait"])
            if int(owed["blocked_units"]) > 0:
                row[KEY_ORDER_BLOCKED] = String(owed["blocked_reason"])
            if militia_only_good(band, String(row.get("good", ""))):
                row[KEY_MILITIA_ONLY] = true
        rows.append(row)
    var out := band.duplicate()
    out[KEY_ROWS] = rows
    return out

## Is the band's whole shortage of `good` the militia's (#1077)? True when its craft suggestion for the good has sources
## and every one is the militia's: the people going without are then the militia, not workers short of a tool.
static func militia_only_good(band: Dictionary, good: String) -> bool:
    for suggestion in band.get(HudCraftingVocab.BAND_CRAFT_SUGGESTIONS_KEY, []):
        if String((suggestion as Dictionary).get(HudCraftingVocab.SUGGESTION_ITEM_ID_KEY, "")) == good:
            return ProductionSuggestionText.only_militia(suggestion)
    return false

## What is STILL short once the queued moves, the bench's orders and a neighbour's bench are counted: `0` = covered by an order.
## Starts from the shortage BEFORE the bench (the wire's `short` already nets what the bench finishes, so taking the order off
## it again would count those units twice); a row the sim says is not short is never short here.
static func uncovered_short(row: Dictionary) -> int:
    if int(row.get("short", 0)) <= 0:
        return 0
    return maxi(short_before_bench(row) - coming_of(row) - ordered_of(row) - making_of(row), 0)

## The status word with the making count joined on (`short 3 · 2 being made`).
static func status_with_making(row: Dictionary) -> String:
    var status := status_text(row)
    var making := making_text(row)
    if making == "" and ordered_of(row) > 0 and (is_short(row) or is_below_goal(row)):
        making = ordered_text(row)
    return status if making == "" else STATUS_MAKING_JOIN_FORMAT % [status, making]

## The row's full sentence, the tooltip. `maker_name` is the maker band's name (`HudFormat.ANOTHER_BAND_NAME` when unresolved).
static func tip_text(row: Dictionary, names: Dictionary = {}, maker_name: String = HudFormat.ANOTHER_BAND_NAME) -> String:
    var tip := TIP_HAVE_FORMAT % [good_title(String(row.get("good", "")), names),
        int(floorf(float(row.get("stock", 0.0))))]
    if float(row.get("use", 0.0)) > 0.0:
        tip += TIP_USE_FORMAT % float(row.get("use", 0.0))
    var net := float(row.get("net", 0.0))
    if absf(net) >= 0.05:
        tip += TIP_NET_FORMAT % ["+" if net > 0.0 else "−", absf(net)]
    if float(row.get("goal", 0.0)) > 0.0:
        tip += TIP_GOAL_FORMAT % int(roundf(float(row.get("goal", 0.0))))
    if float(row.get("hands", 0.0)) > 0.0:
        tip += TIP_HANDS_FORMAT % int(roundf(float(row.get("hands", 0.0))))
    if shown_short(row) > 0:
        tip += TIP_SHORT_FORMAT % shown_short(row)
    var runout := float(row.get("runout", NO_RUNOUT))
    if runout >= 0.0 and int(row.get("status", STATUS_KEPT_UP)) <= STATUS_BELOW_GOAL:
        tip += TIP_OUT_TEXT if is_out(row) else TIP_RUNOUT_FORMAT % turns_phrase(int(ceilf(runout)))
    if int(row.get("status", STATUS_KEPT_UP)) == STATUS_SPARE:
        tip += TIP_SPARE_FORMAT % give_at(row, URGENCY_ROUTINE)
    if is_helps_growth(row):
        tip += TIP_LINE_JOIN + TIP_HELPS_GROWTH_FORMAT % int(ceilf(float(row.get("use", 0.0))))
    if float(row.get("people_without", 0.0)) >= 1.0:
        tip += (TIP_MILITIA_FORMAT if bool(row.get(KEY_MILITIA_ONLY, false)) else TIP_PEOPLE_FORMAT) \
            % int(roundf(float(row.get("people_without", 0.0))))
    if making_of(row) > 0:
        tip += TIP_LINE_JOIN + TIP_MAKING_FORMAT % [maker_name, making_of(row)]
    if ordered_of(row) > 0:
        tip += TIP_LINE_JOIN + TIP_ORDERED_FORMAT % ordered_of(row)
        if String(row.get(KEY_ORDERED_WAIT, "")) != "":
            tip += TIP_ORDERED_WAIT_FORMAT % String(row[KEY_ORDERED_WAIT])
    var open_split := split_tip(row)
    if open_split != "":
        tip += TIP_LINE_JOIN + open_split
    var committed := int(ceilf(float(row.get("committed", 0.0))))
    if committed > 0:
        tip += TIP_LINE_JOIN + TIP_COMMITTED_FORMAT % committed
    if coming_of(row) > 0:
        tip += TIP_LINE_JOIN + TIP_COMING_FORMAT % coming_of(row)
    if leaving_of(row) > 0:
        tip += TIP_LINE_JOIN + TIP_LEAVING_FORMAT % leaving_of(row)
    return tip

## The moved slot's queued-move words: `1 coming` on a receiver (unless the status already says it), `1 leaving` on a giver, else `""`.
## It outranks last turn's `+1` chip and the making count for that slot; both stay on the tooltip.
static func queued_text(row: Dictionary) -> String:
    if coming_of(row) > 0 and not is_covered(row):
        return COMING_FORMAT % coming_of(row)
    if leaving_of(row) > 0:
        return LEAVING_FORMAT % leaving_of(row)
    return ""

## The trend arrow after the figure: `1` up (the forecast stands `TREND_MIN_UNITS` or more above the stock), `-1` down, `0` none.
static func trend(row: Dictionary) -> int:
    var change := float(row.get("forecast", 0.0)) - float(row.get("stock", 0.0))
    if change >= TREND_MIN_UNITS:
        return 1
    if -change >= TREND_MIN_UNITS:
        return -1
    return 0

## The mark the row's bar carries, in the units the row prints: its goal, or for a kit with no goal the hands its workers need;
## `-1.0` when the row has neither.
static func trend_mark(row: Dictionary) -> float:
    if float(row.get("goal", 0.0)) > 0.0:
        return roundf(float(row.get("goal", 0.0)))
    if is_kit(row) and float(row.get("hands", 0.0)) > 0.0:
        return roundf(float(row.get("hands", 0.0)))
    return -1.0

## **THE TREND ARROW'S COLOUR.** Up is `HEALTHY`. Down is `DANGER` when the band holds no more than the row's mark (have, as printed, at or
## below it), and the calm grey while it is still above it. A row with no mark at all is `DANGER` only when it is short, hungry or
## running out (`lasts N turns`), else grey.
static func trend_color(row: Dictionary) -> Color:
    var direction := trend(row)
    if direction > 0:
        return HudStyle.HEALTHY
    if direction == 0:
        return HudStyle.INK_DIM
    var mark := trend_mark(row)
    if mark >= 0.0:
        return HudStyle.DANGER if floorf(float(row.get("stock", 0.0))) <= mark else HudStyle.INK_DIM
    var status := int(row.get("status", STATUS_KEPT_UP))
    return HudStyle.DANGER if status == STATUS_SHORT or status == STATUS_HUNGRY or status == STATUS_FALLING else HudStyle.INK_DIM

const TREND_TIP_RISING := "Rising"
const TREND_TIP_FALLING := "Falling"
const TREND_TIP_FALLING_ABOVE_GOAL := "Falling, but still above its goal"

## The arrow's hover, `""` when the row has no arrow.
static func trend_tip(row: Dictionary) -> String:
    var direction := trend(row)
    if direction > 0:
        return TREND_TIP_RISING
    if direction < 0:
        return TREND_TIP_FALLING if trend_color(row) == HudStyle.DANGER or trend_mark(row) < 0.0 else TREND_TIP_FALLING_ABOVE_GOAL
    return ""

## The hover over a leader row's goal handle.
static func handle_tip(row: Dictionary, value: int, names: Dictionary = {}, count_names: Dictionary = {}) -> String:
    var good := String(row.get("good", ""))
    if is_turns_good(good):
        return HANDLE_TURNS_TIP_FORMAT % [value, good_label(good, names)]
    return HANDLE_UNITS_TIP_FORMAT % [value, count_label(good, value, names, count_names)]

## The hover over a kit row's hands tick.
static func hands_tip(row: Dictionary, names: Dictionary = {}, count_names: Dictionary = {}) -> String:
    var hands := int(roundf(float(row.get("hands", 0.0))))
    return HANDS_TIP_FORMAT % [hands, count_label(String(row.get("good", "")), hands, names, count_names)]

## The bar's full-width value on a row: fixed for a leader band's (so a drag does not rescale), flexible otherwise.
static func bar_scale(row: Dictionary, leader: bool) -> float:
    var stock := float(row.get("stock", 0.0))
    var forecast := maxf(float(row.get("forecast", 0.0)), 0.0)
    var use := float(row.get("use", 0.0))
    var hands := float(row.get("hands", 0.0))
    var goal := float(row.get("goal", 0.0))
    var good := String(row.get("good", ""))
    var scale: float
    if leader:
        if is_kit(row):
            scale = maxf(hands * SCALE_KIT_HANDS_FACTOR, SCALE_KIT_MIN_UNITS)
        elif is_turns_good(good):
            scale = SCALE_FOOD_TURNS * maxf(use, SCALE_FLOOR)
        else:
            scale = maxf(SCALE_MATERIAL_MIN_UNITS, SCALE_MATERIAL_TURNS * use)
        scale = maxf(scale, goal)
    else:
        scale = maxf(maxf(goal, hands) * SCALE_CHIEFLESS_GOAL_FACTOR, use * SCALE_CHIEFLESS_USE_TURNS)
    return maxf(maxf(scale, maxf(stock, forecast)), SCALE_FLOOR)

## The least a goal can be set to by a handle or a step.
static func goal_floor(row: Dictionary) -> int:
    return KIT_GOAL_MIN if is_kit(row) else GOAL_MIN

## A goal stepped from `current` by one press; the coarse step with Shift.
static func stepped_goal(row: Dictionary, current: int, direction: int, coarse: bool) -> int:
    return maxi(current + direction * (KEY_STEP_SHIFT if coarse else KEY_STEP), goal_floor(row))

## What the handle's position means as the row's `goal_value`: turns for food and fodder (units / use), else units.
static func value_at(row: Dictionary, units: float) -> int:
    var good := String(row.get("good", ""))
    var value := units
    if is_turns_good(good):
        value = units / maxf(float(row.get("use", 0.0)), SCALE_FLOOR)
    return maxi(int(roundf(value)), goal_floor(row))

## The inverse: the handle's units for a goal value.
static func units_of(row: Dictionary, value: int) -> float:
    if is_turns_good(String(row.get("good", ""))):
        return float(value) * float(row.get("use", 0.0))
    return float(value)

# ---- Moved this turn ----------------------------------------------------------------------------------------

## The cause code of a local delivery on a transfer crossing (`TransferCause::Delivered`).
const CAUSE_DELIVERED := HudTradeVocab.CAUSE_DELIVERED

# ---- Asks ---------------------------------------------------------------------------------------------------

## The leader band's asks that are not snoozed at `turn`, most urgent first.
static func live_asks(band: Dictionary, turn: int) -> Array:
    var out: Array = []
    var asks: Variant = band.get(KEY_ASKS, [])
    if not (asks is Array):
        return out
    for ask in asks as Array:
        var until := int((ask as Dictionary).get("snoozed_until", NOT_SNOOZED))
        if until != NOT_SNOOZED and until > turn:
            continue
        # What a queued move already brings is not asked for again: covered -> gone, partial -> the smaller count.
        var left := maxi(int((ask as Dictionary).get("want", 0)) - coming_of(row_of(band, String((ask as Dictionary).get("good", "")))), 0)
        if left <= 0:
            continue
        var netted: Dictionary = (ask as Dictionary).duplicate()
        netted["want"] = left
        out.append(netted)
    out.sort_custom(short_less)
    return out

## One band's distance to another, from its own pooling links (`-1` when the other is out of reach).
static func distance_to(band: Dictionary, other_band_id: int) -> int:
    for link in band.get(KEY_LINKS, []) as Array:
        if int((link as Dictionary).get("band_id", -1)) == other_band_id:
            return int((link as Dictionary).get("distance_tiles", 0))
    return -1

# ---- Goods left in the open (#1077) ------------------------------------------------------------------------

## A material or kit row's spare units split in two: `sheltered` lies under a storehouse's roof and `open` lies in the
## open, where it wears out. Both are 0 for food, fodder and a good with none spare.
const KEY_OPEN := "open"
const KEY_SHELTERED := "sheltered"
const KEY_IN_STORES := "in_stores"
## The `used` source word for what the weather took (`HudProductionVocab.FLOW_SOURCE_NAMES`).
const WEATHER_SOURCE := "weather"
const KEY_USED := "used"
const KEY_FLOW_SOURCE := "source"
const KEY_FLOW_AMOUNT := "amount"
## `4 in the storehouse · 6 in the open, wearing out`: the row's hover, each half dropped when it is nothing.
const TIP_SAFE_FORMAT := "%d in the storehouse"
const TIP_OPEN_FORMAT := "%d in the open, wearing out"
const TIP_SPLIT_JOIN := " · "
## `+12 in stores nearby`: what open stores in reach hold of the good, beside the stock, never in it.
const IN_STORES_FORMAT := "+%d in stores nearby"
const IN_STORES_TIP := "Stores in reach that nobody else is using."
## The bar's second tone, the part of the stock lying in the open, is `HudStyle.WARN`.

## How much of the warning amber the open part of a bar carries over the bar's own ground: a second tone against the
## calm safe part that does not make every material row bright amber before a people has learned Storage.
const OPEN_TONE_STRENGTH := 0.55
const WEARING_BUILD_TIP := "Spare goods under a storehouse's roof do not wear out."
const WEARING_BUILD_META := &"stores_build_storehouse"
## The storage branch a storehouse stands on, and the pick's mission and banner word.
const STOREHOUSE_BRANCH := HudStorageVocab.GOODS_BRANCH
const STOREHOUSE_PICK_MISSION := "storehouse"
const STOREHOUSE_PICK_COMMAND := "storehouse"
const STOREHOUSE_PICK_INSTRUCTION := "click a tile for the storehouse"

## A transfer crossing through a store (`TransferCause::IntoStore` / `FromStore`), and the words of its line.
const CAUSE_INTO_STORE := 13
const CAUSE_FROM_STORE := 14
const MOVED_INTO_STORE_FORMAT := "−%d · Put in a %s"
const MOVED_FROM_STORE_FORMAT := "+%d · From a %s"
## What a crossing's store is called when the client cannot look the tile up.
const STORE_KIND_FALLBACK := "store"

static func open_of(row: Dictionary) -> float:
    return maxf(float(row.get(KEY_OPEN, 0.0)), 0.0)

static func sheltered_of(row: Dictionary) -> float:
    return maxf(float(row.get(KEY_SHELTERED, 0.0)), 0.0)

static func in_stores_of(row: Dictionary) -> float:
    return maxf(float(row.get(KEY_IN_STORES, 0.0)), 0.0)

## Does part of the row's stock lie in the open? Only a material or kit row says so.
static func has_open(row: Dictionary) -> bool:
    return open_of(row) > 0.0 and String(row.get("group", "")) != GROUP_FOOD

## Whole units for a figure that is above nothing: never `0` for a part that exists.
static func whole_units(value: float) -> int:
    return maxi(roundi(value), 1) if value > 0.0 else 0

## The row's `4 in the storehouse · 6 in the open, wearing out`, `""` when nothing lies in the open.
static func split_tip(row: Dictionary) -> String:
    if not has_open(row):
        return ""
    var parts: Array[String] = []
    if sheltered_of(row) > 0.0:
        parts.append(TIP_SAFE_FORMAT % whole_units(sheltered_of(row)))
    parts.append(TIP_OPEN_FORMAT % whole_units(open_of(row)))
    return TIP_SPLIT_JOIN.join(parts)

## The part of the stock the bar draws in the open's tone, in units (never more than the stock).
static func open_units(row: Dictionary) -> float:
    if not has_open(row):
        return 0.0
    return minf(open_of(row), maxf(float(row.get("stock", 0.0)), 0.0))

## `+12 in stores nearby`, `""` when no open store in reach holds any of the good.
static func in_stores_text(row: Dictionary) -> String:
    var held := in_stores_of(row)
    return IN_STORES_FORMAT % whole_units(held) if held > 0.0 else ""

## What the weather took of the row's good this turn (its `used` entry of source `weather`).
static func weather_loss(row: Dictionary) -> float:
    var total := 0.0
    for entry in row.get(KEY_USED, []):
        if entry is Dictionary and String((entry as Dictionary).get(KEY_FLOW_SOURCE, "")) == WEATHER_SOURCE:
            total += float((entry as Dictionary).get(KEY_FLOW_AMOUNT, 0.0))
    return total

## **THE ONE PREDICATE for "this good is wearing out in the open"**: the weather took some of it this turn AND some of the stock lies
## in the open (food never does). The cloud on a row, the whole-unit number it shows and the band's offer of a storehouse all read it,
## so a Build button never stands with no cloud on any row and a cloud never reads 0.
static func is_wearing(row: Dictionary) -> bool:
    return has_open(row) and weather_loss(row) > 0.0

## The rows wearing out in the open, most lost first (ties by good id): `[{good, lost}]`. Empty when the band loses nothing.
static func wearing_goods(band: Dictionary) -> Array:
    var out: Array = []
    for row_variant in rows_of(band):
        var row: Dictionary = row_variant
        if is_wearing(row):
            out.append({"good": String(row.get("good", "")), "lost": weather_loss(row)})
    out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
        if not is_equal_approx(float(a["lost"]), float(b["lost"])):
            return float(a["lost"]) > float(b["lost"])
        return String(a["good"]) < String(b["good"]))
    return out

## The colour of the part of a bar wearing out in the open.
static func open_tone() -> Color:
    return HudStyle.LINE_SOFT.lerp(HudStyle.WARN, OPEN_TONE_STRENGTH)

## Does the STORES head offer a storehouse build? Something must be wearing out (`wearing_goods`), and the band's published `storage_saves` row for the storehouse is sent
## only while this band has no storehouse of its own on its tile, so its presence with the lesson known and no build
## declared is the offer. `tile_kept` is NOT a "one stands here" flag: it says the rung is a tile improvement and
## the sim sends it `true` on every storehouse row.
static func offers_storehouse(band: Dictionary) -> bool:
    if wearing_goods(band).is_empty():
        return false
    var save := HudStorageVocab.save_of(band, STOREHOUSE_BRANCH)
    return not save.is_empty() and bool(save.get(HudStorageVocab.LESSON_KNOWN_KEY, false)) \
        and not bool(save.get(HudStorageVocab.DECLARED_KEY, false))

# ---- Stores as givers, and a tribe store's goals (#1077, piece 2) ------------------------------------------------

## The cohort's published fetch reach: `open_stores` is `[{x, y, branch}]`, nearest first, exactly the stores the sim's
## `supply_move ... store` accepts for that band; `fetch_room` is the carry weight the band can still take this turn.
const KEY_OPEN_STORES := "open_stores"
const KEY_FETCH_ROOM := "fetch_room"
## A `supply_move` payload names a store by this key: `{x, y, branch}`; the sender is the store, the receiver `to`.
const KEY_STORE := "store"
const KEY_STORE_X := "x"
const KEY_STORE_Y := "y"
const KEY_STORE_BRANCH := "branch"
## A store giver's key in the sheet's amounts, beside the integer band ids: `store:33,9:goods_stores`.
const STORE_KEY_FORMAT := "store:%d,%d:%s"
const STORE_KEY_PREFIX := "store:"
## `Storage pit · 3 hexes`, `Storehouse · here`, `Granary · 1 hex`.
const STORE_GIVER_NAME_FORMAT := "%s · %s"
const DISTANCE_HERE := "here"
const DISTANCE_ONE := "1 hex"
const DISTANCE_MANY_FORMAT := "%d hexes"
## The line under a store giver: what it holds of the good, and the receiving band's own limit once that binds.
const STORE_HOLDS_FORMAT := "Holds %d %s"
const STORE_CARRY_LIMIT_FORMAT := "Your band can carry %d more this turn"
## What the same row says once the pack has nothing left to give.
const STORE_CARRY_FULL := "Your band is carrying all it can this turn"
## The dock echo of a fetch: `Fetching 12 hides from a storehouse to Ashfell`.
const FETCH_MESSAGE_FORMAT := "Fetching %s from a %s to %s"
## What a store reads as when the frame carries no row for its tile.
const STORE_GIVER_FALLBACK := "Store"
## The head of a sheet opened on a store when the picked good is not wanted: what the store holds, never a shortage.
const STORE_HEAD_FORMAT := "The %s holds %d %s"
const STORE_HEAD_FALLBACK := "store"
## The left column's head on a store focus with nothing short.
const LEFT_STORE_HEAD := "THE STORE HOLDS"
## Takes all that fits of the picked good, on a store focus where it is not short.
const TAKE_ALL := "Take all"
const TAKE_ALL_FULL_TIP := "Your band is carrying all it can this turn."

## A band's reading of a good it has no row for: none held, nothing wanted, no goal. `group` is the good's own.
static func empty_row(good: String, group: String) -> Dictionary:
    return {"good": good, "group": group, "stock": 0.0, "goal": 0.0, "short": 0, "status": STATUS_KEPT_UP, "coming": 0, "leaving": 0}
const STORE_GOAL_VERB := "store_goal"
## The `store_goal` payload: `value` is the goal in units; `clear` is true for the way back to Any.
const KEY_GOAL_VALUE := "value"
const KEY_GOAL_CLEAR := "clear"
const GOAL_MESSAGE_FORMAT := "%s's goal for %s is now %s"
const GOAL_CLEAR_MESSAGE_FORMAT := "%s takes any %s again"
const STORE_GOAL_FALLBACK_NAME := "The store"

## `3 hexes` / `1 hex` / `here`.
static func distance_words(hexes: int) -> String:
    if hexes <= 0:
        return DISTANCE_HERE
    return DISTANCE_ONE if hexes == 1 else DISTANCE_MANY_FORMAT % hexes

## The goal's face on the store sheet: unset reads `Any`, 0 reads `None`, else the number.
const GOAL_ANY := "Any"
const GOAL_NONE := "None"
static func goal_words(goal: int) -> String:
    if goal < 0:
        return GOAL_ANY
    return GOAL_NONE if goal == 0 else str(goal)

## The goal value for "no goal" in the sheet's own reading.
const GOAL_UNSET := -1

# ---- The tribe store sheet (#1077, piece 2) -----------------------------------------------------------------------

const STORE_SHEET_WIDTH := 560.0
const STORE_SHEET_ROW_HEIGHT := 34.0
const STORE_SHEET_VALUE_WIDTH := 56.0
const STORE_SHEET_STOCK_WIDTH := 84.0
const STORE_SHEET_ANY_WIDTH := 52.0
const STORE_SHEET_TITLE_FORMAT := "%s · %s"
const STORE_SHEET_HINT := "The most of each good it takes from your bands. Any takes what they can spare."
const STORE_SHEET_NO_LEADER := "Goals need a leader, and the tribe has none yet."
const STORE_SHEET_STOCK_FORMAT := "%d held"
const STORE_SHEET_ANY_TIP := "Back to Any: take whatever the bands can spare."
## A row for a good the store takes by default and holds none of, with no limit set: its mark, name and count are dimmed to this alpha.
const STORE_SHEET_DIM_ALPHA := 0.45
const STORE_SHEET_DIM_META := &"store_goal_dim"
## The Fetch button in the store page's footer.
const FETCH_BUTTON := "Fetch"
const FETCH_TIP := "Take goods from this store with the band you have open."

# ---- The store page (one page for a tile store or monument of ours) -----------------------------------------------------
## The page grows with its content up to the stage region's height less this margin top and bottom, then ONLY the goods list scrolls.
const STORE_PAGE_REGION_MARGIN := 12.0
## The page's id on the nodes a harness finds it by.
const STORE_PAGE_NAME := "StorePage"
const STORE_PAGE_TITLE_FORMAT := "%s · %d / %d"
const STORE_PAGE_OWNER_FORMAT := "%s · %s"
const STORE_PAGE_REACH_TRIBE := "Open to the tribe's bands in reach"
const STORE_PAGE_REACH_ALL := "Open to any band in reach"
const STORE_PAGE_STOP := "Stop"
## Stop's hover: `turns_if_unkept` is the turns a kept store lasts once nobody works it (`-1` = the sim states none).
const STORE_PAGE_STOP_TIP_GOODS_TURNS := "Nobody will work here. It falls in after about %d turns, and what's inside is lost."
const STORE_PAGE_STOP_TIP_GOODS := "Nobody will work here. It falls in, and what's inside is lost."
const STORE_PAGE_STOP_TIP_BARE_TURNS := "Nobody will work here. It falls in after about %d turns."
const STORE_PAGE_STOP_TIP_BARE := "Nobody will work here. It falls in."
## The one line above the list when the store also keeps the bands' own goods (the weight, in the title's unit).
const STORE_PAGE_SHELTERED_FORMAT := "Also keeping your bands' own goods: %d"
const STORE_PAGE_SHELTERED_SEPARATOR := ", "
const STORE_PAGE_SHELTERED_META := &"store_page_sheltered_line"
## The button where nobody works the store: `Take over` where it has no owner (the pick beside it becomes its owner), `Send workers`
## where one of ours owns it (the workers go to the owner).
const STORE_PAGE_TAKE_OVER := "Take over"
const STORE_PAGE_TAKE_OVER_TIP := "It becomes theirs, along with everything inside."
const STORE_PAGE_SEND_WORKERS := "Send workers"
const STORE_PAGE_SEND_WORKERS_TIP := "Workers go to keep it standing."
const STORE_PAGE_TAKE_OVER_META := &"store_page_take_over"
const STORE_PAGE_SEND_WORKERS_META := &"store_page_send_workers"
const STORE_PAGE_OPEN := "Open"
const STORE_PAGE_OPEN_TIP := "Open this store's page."
const STORE_PAGE_LIST_SCROLL_META := &"store_goal_scroll"
const STORE_PAGE_FOOTER_META := &"store_page_footer"
const STORE_PAGE_CHIP_META := &"store_page_chip"
const STORE_SHEET_CLOSE_META := &"store_goal_close"

# ---- The row's right-hand cells as number + icon (#1077, Ray's playtest) ----------------------------------------------
#
# Every word in a row's right-hand cells is a NUMBER then an ICON, with the meaning on the cell's hover. `row_cells` is the one
# reading of it: measure, draw, hover and the harness's assertions all read it. `status_text` and friends stay as the WORDS for
# hovers and the Supply sheet.

## A cell's icon is one of `hud:<mark>` (a coloured `HudSprites` mark, drawn untinted), `symbol:<key>` (white `SymbolSprites` art,
## tinted with the cell's ink) or `glyph:<char>` (a bundled-font glyph, drawn in the cell's ink).
const ICON_HUD_PREFIX := "hud:"
const ICON_SYMBOL_PREFIX := "symbol:"
const ICON_GLYPH_PREFIX := "glyph:"
const ICON_STORE := "hud:storehouse"
const ICON_GIVE := "symbol:give"
const ICON_FLAG := "symbol:flag"
const ICON_WARN := "symbol:warn"
const ICON_STARVING := "hud:starving"
const ICON_FOLLOW := "hud:follow"
const ICON_MARCH := "hud:march"
const ICON_CRAFT := "symbol:craft"
const ICON_RAIN := "symbol:rain"
const ICON_CHECK := "glyph:✓"
const ICON_HOURGLASS := "glyph:⧗"
const ICON_FOOD_GROUP := "hud:food"
const ICON_MATERIAL_GROUP := "hud:timber"
const ICON_KIT_GROUP := "hud:equipment"
## Which of the row's three columns a cell sits in.
const SLOT_WEARING := "wearing"
const SLOT_NEAR := "near"
const SLOT_MOVED := "moved"
const SLOT_STATUS := "status"
## The icon's side in a row, and the gaps: number to icon, and one pair to the next.
const CELL_ICON_SIZE := 16.0
const CELL_TEXT_GAP := 3.0
const CELL_PAIR_GAP := 8.0
## A head's icon, a touch under the row's.
const HEAD_ICON_SIZE := 14.0
## The hover of each cell: one short sentence with the number in it.
const CELL_TIP_NEAR := "%d in stores nearby that nobody else is using"
const CELL_TIP_SPARE := "%d to spare"
const CELL_TIP_UNUSED := "Nobody uses it: all %d can go"
const CELL_TIP_BELOW := "Below its goal"
const CELL_TIP_FILLING := "Filling up toward its goal"
const CELL_TIP_KEPT := "Kept up"
const CELL_TIP_SHORT := "Short %d"
const CELL_TIP_HUNGRY := "Hungry: short %d"
const CELL_TIP_LASTS := "Lasts %s"
const CELL_TIP_HELPS := "Helps growth"
const CELL_TIP_MAKING := "%s is making %d for this band"
const CELL_TIP_ORDERED := "%d ordered at the bench"
const CELL_TIP_SUMMARY_SHORT := "%d short"
const CELL_TIP_SUMMARY_BELOW := "%d below goal"
const CELL_TIP_SUMMARY_FILLING := "%d filling"
const CELL_TIP_SUMMARY_KEPT := "%d kept up"
## The rain cloud on a row wearing out in the open, and the head's Build button.
const CELL_TIP_WEARING := "%d in the open, wearing out"
const WEARING_BUILD_FACE := "Build"
const WEARING_BUILD_TIP_HEAD := "Build a storehouse"

static func cell(slot: String, text: String, icon: String, ink: Color, tip: String) -> Dictionary:
    return {"slot": slot, "text": text, "icon": icon, "ink": ink, "tip": tip}

## **A ROW'S RIGHT-HAND CELLS**, left to right: `[{slot, text, icon, ink, tip}]`. `chip_text` / `chip_tip` are last turn's moved
## chip (`+12` and the band's name); `maker_name` names a neighbour's bench for the making cell's hover. An icon-alone cell has
## `text == ""`.
static func row_cells(row: Dictionary, chip_text: String = "", chip_tip: String = "", maker_name: String = HudFormat.ANOTHER_BAND_NAME) -> Array:
    var cells: Array = []
    if is_wearing(row):
        cells.append(cell(SLOT_WEARING, str(whole_units(open_of(row))), ICON_RAIN, open_tone(), CELL_TIP_WEARING % whole_units(open_of(row))))
    var near := in_stores_of(row)
    if near > 0.0:
        cells.append(cell(SLOT_NEAR, "+%d" % whole_units(near), ICON_STORE, HudStyle.INK_DIM, CELL_TIP_NEAR % whole_units(near)))
    var queued := queued_text(row)
    if queued != "":
        var arriving := coming_of(row) > 0 and not is_covered(row)
        cells.append(cell(SLOT_MOVED, ("+%d" % coming_of(row)) if arriving else "−%d" % leaving_of(row), ICON_MARCH,
            HudStyle.HEALTHY if arriving else HudStyle.INK_DIM, TIP_COMING_FORMAT % coming_of(row) if arriving else TIP_LEAVING_FORMAT % leaving_of(row)))
    elif chip_text != "":
        cells.append(cell(SLOT_MOVED, chip_text, ICON_MARCH, HudStyle.INK_DIM,
            chip_tip if chip_tip != "" else chip_text))
    cells.append_array(_status_cells(row))
    var making := making_of(row)
    if making > 0:
        cells.append(cell(SLOT_STATUS, "+%d" % making, ICON_CRAFT, HudStyle.INK_DIM, CELL_TIP_MAKING % [maker_name, making]))
    elif ordered_of(row) > 0 and (is_short(row) or is_below_goal(row)):
        cells.append(cell(SLOT_STATUS, "+%d" % ordered_of(row), ICON_CRAFT, HudStyle.INK_DIM, CELL_TIP_ORDERED % ordered_of(row)))
    return cells

## The status as cells: the same cases as `status_text`, drawn as number + icon.
static func _status_cells(row: Dictionary) -> Array:
    var ink := status_color(row)
    if is_covered(row):
        return [cell(SLOT_STATUS, "+%d" % coming_of(row), ICON_MARCH, ink, TIP_COMING_FORMAT % coming_of(row))]
    if is_filling(row):
        return [cell(SLOT_STATUS, "", ICON_FLAG, HudStyle.INK_DIM, CELL_TIP_FILLING)]
    var short := shown_short(row)
    match int(row.get("status", STATUS_KEPT_UP)):
        STATUS_HUNGRY:
            return [cell(SLOT_STATUS, str(short), ICON_STARVING, ink, CELL_TIP_HUNGRY % short)]
        STATUS_SHORT:
            return [cell(SLOT_STATUS, str(short), ICON_WARN, ink, CELL_TIP_SHORT % short)]
        STATUS_BELOW_GOAL:
            return [cell(SLOT_STATUS, "", ICON_FLAG, ink, CELL_TIP_BELOW)]
        STATUS_SPARE:
            var spare := int(row.get("give_routine", 0))
            return [cell(SLOT_STATUS, str(spare), ICON_GIVE, HudStyle.INK_DIM, CELL_TIP_SPARE % spare)]
        STATUS_UNUSED:
            var unused := int(floorf(float(row.get("stock", 0.0))))
            return [cell(SLOT_STATUS, str(unused), ICON_GIVE, HudStyle.INK_DIM, CELL_TIP_UNUSED % unused)]
        STATUS_FALLING:
            var turns := int(floorf(float(row.get("runout", 0.0))))
            return [cell(SLOT_STATUS, str(turns), ICON_HOURGLASS, ink, CELL_TIP_LASTS % turns_phrase(turns))]
        STATUS_HELPS_GROWTH:
            return [cell(SLOT_STATUS, "", ICON_FOLLOW, ink, CELL_TIP_HELPS)]
    return [cell(SLOT_STATUS, "", ICON_CHECK, HudStyle.INK_DIM, CELL_TIP_KEPT)]

## The cells of one slot, in order.
static func cells_in(cells: Array, slot: String) -> Array:
    return cells.filter(func(c: Dictionary) -> bool: return String(c["slot"]) == slot)

## The STORES head's summary as cells: `2` short (its worst ink), `6` below goal (amber), `8` kept up (dim); a `3` filling flag when
## nothing else is left to say. All kept up reads the one check.
static func summary_cells(drawn: int, short: int, below: int, filling: int, short_ink: Color) -> Array:
    var cells: Array = []
    if short > 0:
        cells.append(cell(SLOT_STATUS, str(short), ICON_WARN, short_ink, CELL_TIP_SUMMARY_SHORT % short))
    if below > 0:
        cells.append(cell(SLOT_STATUS, str(below), ICON_FLAG, HudStyle.WARN, CELL_TIP_SUMMARY_BELOW % below))
    var kept := drawn - short - below - filling
    if kept > 0:
        cells.append(cell(SLOT_STATUS, str(kept), ICON_CHECK, HudStyle.INK_DIM, CELL_TIP_SUMMARY_KEPT % kept))
    if cells.is_empty() and filling > 0:
        cells.append(cell(SLOT_STATUS, str(filling), ICON_FLAG, HudStyle.INK_DIM, CELL_TIP_SUMMARY_FILLING % filling))
    return cells

## Stop's hover: the turns a kept store lasts once nobody works it, or the sentence without a number.
static func stop_tip(has_contents: bool, turns_if_unkept: int) -> String:
    if turns_if_unkept >= 0:
        return (STORE_PAGE_STOP_TIP_GOODS_TURNS if has_contents else STORE_PAGE_STOP_TIP_BARE_TURNS) % turns_if_unkept
    return STORE_PAGE_STOP_TIP_GOODS if has_contents else STORE_PAGE_STOP_TIP_BARE
