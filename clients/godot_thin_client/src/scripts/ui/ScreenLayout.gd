class_name ScreenLayout
extends RefCounted

## **Where everything stands**: the one owner of the new surfaces' rectangles. Pure maths in canvas px,
## no nodes. A new surface reads its rect from `compute`; nothing else places one.

## The keys of the returned Dictionary.
const ROOM := "room"
const EVENTS := "events"
const PANEL := "panel"
const PANEL_TEXT := "panel_text"
const CORNER := "corner"
const SHEET := "sheet"
const CLEAR := "clear"
## `true` under `SMALL_BELOW`.
const SMALL := "small"

## A canvas narrower or lower than this uses the small-screen layout.
const SMALL_BELOW := Vector2(1600, 900)
## The events rows run to this width at most.
const EVENTS_WIDTH := 700.0
const PANEL_WIDTH := 1300.0
const PANEL_HEIGHT := 336.0
## The panel's text block: from its heading line to its foot. A panel with less room than
## `PANEL_HEIGHT` gives up painting, never text.
const TEXT_HEIGHT := 176.0
## The text block of a subject with no columns: the heading line alone.
const STRIP_TEXT_HEIGHT := 64.0
## With no painting, the glass above the heading line: enough to fade in.
const STRIP_LEAD := 48.0
const TEXT_INSET := 84.0
const TEXT_WIDTH := 1098.0
## The normal layout's text stops this short of the corner.
const TEXT_CORNER_GAP := 16.0
const SMALL_TEXT_INSET := 24.0
const SMALL_TEXT_RIGHT := 20.0
## The detail card is its left inset (the panel text's), its words, and the fade on its right.
const CARD_TEXT_WIDTH := 400.0
const CARD_FADE := 64.0
## Between the detail card's foot and the panel's heading line, where the panel is only its text.
const SHEET_GAP := 12.0
## A card squeezed lower than this stands over the events instead.
const SHEET_MIN_HEIGHT := 200.0
## The map always keeps at least this to be seen in, over the panels if it must.
const CLEAR_MIN := Vector2(320, 240)


## Where the events', the card's and the panel's words start, from the room's left edge.
static func text_inset(small: bool) -> float:
	return SMALL_TEXT_INSET if small else TEXT_INSET


## `insets` maps a `Side` (`SIDE_LEFT` …) to the px reserved along that edge; a missing side is 0.
## `events_height` is the events block's height, and `corner` the size of what stands in the corner
## (the caller passes the orb alone when the small layout has the panel open). `card_open` is the detail
## card, `columns` whether the panel's subject has any, `events_foot` how far the events' glass fades below
## their rows.
static func compute(canvas: Vector2, insets: Dictionary, events_height: float, corner: Vector2,
		panel_open: bool, card_open: bool = false, columns: bool = true,
		events_foot: float = 0.0) -> Dictionary:
	var small := is_small(canvas)
	var left := float(insets.get(SIDE_LEFT, 0.0))
	var top := float(insets.get(SIDE_TOP, 0.0))
	var room := Rect2(left, top,
		maxf(canvas.x - left - float(insets.get(SIDE_RIGHT, 0.0)), 0.0),
		maxf(canvas.y - top - float(insets.get(SIDE_BOTTOM, 0.0)), 0.0))

	var events := Rect2(room.position,
		Vector2(minf(EVENTS_WIDTH, room.size.x), minf(events_height, room.size.y)))

	# The panel is its text alone with no columns to show a painting over, and under an open card that has
	# no room above the whole panel.
	var card_needs_room := card_open and (small
		or room.size.y - PANEL_HEIGHT - events.size.y < SHEET_MIN_HEIGHT)
	var strip := panel_open and (not columns or card_needs_room)
	var text_height := TEXT_HEIGHT if columns or not panel_open else STRIP_TEXT_HEIGHT
	var panel_height := minf(text_height + STRIP_LEAD if strip else PANEL_HEIGHT, room.size.y)
	var panel := Rect2(room.position.x, room.end.y - panel_height,
		minf(PANEL_WIDTH, room.size.x), panel_height)
	var heading_y := maxf(panel.end.y - text_height, panel.position.y)

	var corner_at := room.end - corner
	if small and panel_open:
		# Beside a tall panel docked along the top it stands over the painting, never over that panel.
		corner_at.y = maxf(panel.position.y - corner.y, room.position.y)
	var corner_rect := Rect2(corner_at.max(Vector2.ZERO), corner.min(canvas))

	var text_left := panel.position.x + text_inset(small)
	var text_right := 0.0
	if small:
		text_right = minf(room.end.x - SMALL_TEXT_RIGHT, panel.end.x)
	else:
		text_right = minf(text_left + TEXT_WIDTH, panel.end.x)
		if corner.x > 0.0 and corner.y > 0.0 and corner_rect.end.y > heading_y:
			text_right = minf(text_right, corner_rect.position.x - TEXT_CORNER_GAP)
	var panel_text := Rect2(text_left, heading_y, maxf(text_right - text_left, 0.0),
		panel.end.y - heading_y)

	# The card never lies over the painting: it ends at the panel's top, or above a text-only panel.
	# (With the card shut and the panel filling the room, its rect is measured to the heading line.)
	var card_foot := heading_y - SHEET_GAP if strip or (not card_open and panel.position.y <= room.position.y) \
		else panel.position.y
	var sheet_foot := maxf(card_foot if panel_open else heading_y - SHEET_GAP, room.position.y)
	var sheet_top := maxf(minf(events.end.y, sheet_foot - SHEET_MIN_HEIGHT), room.position.y)
	var sheet := Rect2(room.position.x, sheet_top,
		minf(text_inset(small) + CARD_TEXT_WIDTH + CARD_FADE, room.size.x), sheet_foot - sheet_top)

	# What hides the map: the events and their fading foot, an open card, and the panel's words.
	var clear_left := sheet.end.x if card_open else room.position.x
	var clear_top := events.end.y + (events_foot if events_height > 0.0 else 0.0)
	var clear_foot := heading_y if panel_open else room.end.y
	var clear := Rect2(clear_left, clear_top, maxf(room.end.x - clear_left, 0.0),
		maxf(clear_foot - clear_top, 0.0))
	var want := clear.size.max(CLEAR_MIN).min(canvas)
	clear = Rect2(clear.position.min(canvas - want).max(Vector2.ZERO), want)

	return {
		ROOM: room,
		EVENTS: events,
		PANEL: panel,
		PANEL_TEXT: panel_text,
		CORNER: corner_rect,
		SHEET: sheet,
		CLEAR: clear,
		SMALL: small,
	}


static func is_small(canvas: Vector2) -> bool:
	return canvas.x < SMALL_BELOW.x or canvas.y < SMALL_BELOW.y
