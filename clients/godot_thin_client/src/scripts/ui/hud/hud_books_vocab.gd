class_name HudBooksVocab

## **THE BOOKS READOUT** (#712, Writing) — the words and readings behind the Food panel's
## `Books  N kept · room for M` popover row and the `Lost to miscount` row's explanation.
##
## A people keeps "books" on its granaries and on the pooling routes goods moved along this turn, and can
## keep track of `books_room` of them (more once it learns writing). Past that a share of the food going
## through them goes missing. The sim publishes every figure on the faction's sedentarization entry
## (`books_kept` / `books_room` / `books_granaries` / `books_routes` / `books_miscount_share`); this
## module only phrases them and never re-derives one.

const KEPT_KEY := "books_kept"
const ROOM_KEY := "books_room"
const GRANARIES_KEY := "books_granaries"
const ROUTES_KEY := "books_routes"
const SHARE_KEY := "books_miscount_share"

## The Food popover's plain `Books  4 kept · room for 6` breakdown row (#1008): the row's key, and its
## `Key: value` form. (The over-room verdict is `VitalsIssues`' "Losing count" card, not a sentence.)
const BOOKS_HOVER_KEY := "Books"
const BOOKS_ROW_FORMAT := BOOKS_HOVER_KEY + ": %d kept · room for %d"
## One sentence per line: a single run-on line spanned the whole map on a 2560-wide viewport.
const BOOKS_TOOLTIP_FORMAT := "Books are your granaries and the routes goods moved along this turn (%s, %s).\n" \
	+ "%s\n" \
	+ "Learning writing makes room for more."
## The loss sentence says what is happening NOW (the published share is this turn's miscount, 0 within room).
const TOOLTIP_LOSS_WITHIN_FORMAT := "Your people can keep track of %d, so nothing goes missing."
const TOOLTIP_LOSS_OVER_FORMAT := "Your people can keep track of %d, and %d%% of the food going through them is going missing."
const PERCENT_PER_UNIT := 100.0

## The knowledge whose `Where, now` is the live books reading rather than the generic unlockless line.
const WRITING_KNOWLEDGE_ID := "writing"
const WHERE_EMPTY := "Nothing is on your books this turn: no granaries, and no routes carried goods."
const WHERE_WITHIN_FORMAT := "Your books hold %d granaries and routes; your people can keep track of %d, so nothing goes missing."
const WHERE_OVER_FORMAT := "Your books hold %d granaries and routes; your people can keep track of %d, so %d%% of the food going through them goes missing."

## `Where, now` for the known `writing` node. `""` when the entry carries no books reading (no
## sedentarization row), so the caller falls back to its generic sentence.
static func where_now(entry: Dictionary) -> String:
	if not entry.has(KEPT_KEY):
		return ""
	var kept := int(entry.get(KEPT_KEY, 0))
	var room := int(entry.get(ROOM_KEY, 0))
	if kept <= 0:
		return WHERE_EMPTY
	if kept <= room:
		return WHERE_WITHIN_FORMAT % [kept, room]
	return WHERE_OVER_FORMAT % [kept, room, miscount_percent(entry)]

static func miscount_percent(entry: Dictionary) -> int:
	return roundi(float(entry.get(SHARE_KEY, 0.0)) * PERCENT_PER_UNIT)

static func has_books(entry: Dictionary) -> bool:
	return int(entry.get(KEPT_KEY, 0)) > 0

static func is_over_room(entry: Dictionary) -> bool:
	return int(entry.get(KEPT_KEY, 0)) > int(entry.get(ROOM_KEY, 0))

static func row(entry: Dictionary) -> String:
	return BOOKS_ROW_FORMAT % [int(entry.get(KEPT_KEY, 0)), int(entry.get(ROOM_KEY, 0))]

static func _counted(count: int, singular: String, plural: String) -> String:
	return "%d %s" % [count, singular if count == 1 else plural]

static func tooltip(entry: Dictionary) -> String:
	if not has_books(entry):
		return ""
	var room := int(entry.get(ROOM_KEY, 0))
	var loss := TOOLTIP_LOSS_WITHIN_FORMAT % room
	if is_over_room(entry):
		loss = TOOLTIP_LOSS_OVER_FORMAT % [room, miscount_percent(entry)]
	return BOOKS_TOOLTIP_FORMAT % [
		_counted(int(entry.get(GRANARIES_KEY, 0)), "granary", "granaries"),
		_counted(int(entry.get(ROUTES_KEY, 0)), "route", "routes"),
		loss]
