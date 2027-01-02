class_name ScreenLayout
extends RefCounted

## **Where everything stands**: the one owner of the new surfaces' rectangles. Pure maths in canvas px,
## no nodes. A new surface reads its rect from `compute`; nothing else places one.

## The keys of the returned Dictionary.
const ROOM := "room"
const EVENTS := "events"
const PANEL := "panel"
const PANEL_TEXT := "panel_text"
## The part of the panel a hex cannot be seen under: its painting, else the heading line down.
const PANEL_HIDES := "panel_hides"
const CORNER := "corner"
const SHEET := "sheet"
const CLEAR := "clear"
## `true` under `SMALL_BELOW`.
const SMALL := "small"
## The big view of one job: as wide as its columns and the fade after them, inside the room less the
## corner (the whole room in the small layout). Empty while it is shut.
const BIG := "big"
## Of `big_fit`, for the big view; `{}` while it is shut.
const BIG_FIT := "big_fit"
const FIT_TWO := "two"
const FIT_COLUMN := "column"
const FIT_PAD := "pad"
const FIT_GAP := "gap"
## Past the last column, solid: the scrollbar stands in it.
const FIT_TAIL := "tail"
const FIT_FADE := "fade"
const FIT_WIDTH := "width"
const Job = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
## `true` while the open card takes the whole room and the panel is not drawn.
const CARD_FILLS := "card_fills"
## `true` while the open card stands over the events, which give way to it.
const CARD_OVER_EVENTS := "card_over_events"
## The work list on the left: its glass (solid, then fading), the solid part that takes the mouse and
## hides the map, and where its words stand. All empty without a list.
const LIST := "list"
const LIST_SOLID := "list_solid"
const LIST_TEXT := "list_text"
## The room beside the list and inside the docked edges: what the map is fitted to. It does not move
## with the panel, the events or a big view.
const FRAME := "frame"
## How far in from a surface's left edge its words start.
const LEAD := "lead"
## Of `compose`: whether the word `Map` is offered, and whether the small map stands in the corner.
const MAP_OFFERED := "map_offered"
const NAV_SHOWN := "nav_shown"

## A canvas narrower or lower than this uses the small-screen layout.
const SMALL_BELOW := Vector2(1600, 900)
## The events rows run to this width at most.
const EVENTS_WIDTH := 700.0
const PANEL_WIDTH := 1300.0
const PANEL_HEIGHT := 336.0
## The panel's text block: from its heading line to its foot. A panel with less room than
## `PANEL_HEIGHT` gives up painting, never text.
const TEXT_HEIGHT := 176.0
## A job's text block: its pictures are taller than the columns, and the painting gives the room.
const JOB_TEXT_HEIGHT := 212.0
## The text block of a subject with no columns: the heading line alone.
const STRIP_TEXT_HEIGHT := 64.0
## With no painting, the glass above the heading line: enough to fade in.
const STRIP_LEAD := 48.0
const TEXT_INSET := 84.0
## A room narrower than this gets the narrow list.
const LIST_NARROW_BELOW := 1600.0
const LIST_SOLID_WIDTH := 500.0
const LIST_FADE_END := 620.0
## Where the list's words end, from its left edge.
const LIST_TEXT_END := 468.0
const LIST_NARROW_SOLID_WIDTH := 440.0
const LIST_NARROW_FADE_END := 480.0
const LIST_NARROW_TEXT_END := 412.0
const LIST_TEXT_MARGIN := 28.0
## Beside the list, a surface's words stand this far in.
const BESIDE_LIST_INSET := 24.0
const TEXT_WIDTH := 1098.0
## Our own band's row widens before it pages: as wide as the paintings are drawn, on a screen that wide.
const BAND_PANEL_WIDTH := 1900.0
const BAND_TEXT_WIDTH := 1752.0
## The normal layout's text stops this short of the corner.
const TEXT_CORNER_GAP := 16.0
const SMALL_TEXT_INSET := 24.0
const SMALL_TEXT_RIGHT := 20.0
## The detail card is its left inset (the panel text's), its words, and the fade on its right.
const CARD_TEXT_WIDTH := 400.0
const CARD_FADE := 64.0
## Between the detail card's foot and the panel's heading line, where the panel is only its text.
const SHEET_GAP := 12.0
## The least height a card's form is usable at (the Split form). Under it above the panel, the card takes the
## whole room; under it below the events, it stands over them.
const CARD_MIN_HEIGHT := 300.0
## The map always keeps at least this to be seen in, over the panels if it must.
const CLEAR_MIN := Vector2(320, 240)


## Where the events', the card's and the panel's words start, from the room's left edge.
static func text_inset(small: bool) -> float:
	return SMALL_TEXT_INSET if small else TEXT_INSET


## The list's three rects in `room`, full height against its left edge.
static func list_rects(room: Rect2) -> Dictionary:
	var narrow := room.size.x < LIST_NARROW_BELOW
	var solid := minf(LIST_NARROW_SOLID_WIDTH if narrow else LIST_SOLID_WIDTH, room.size.x)
	var end := minf(LIST_NARROW_FADE_END if narrow else LIST_FADE_END, room.size.x)
	var words := minf(LIST_NARROW_TEXT_END if narrow else LIST_TEXT_END, room.size.x)
	var margin := minf(LIST_TEXT_MARGIN, words)
	return {
		LIST: Rect2(room.position, Vector2(end, room.size.y)),
		LIST_SOLID: Rect2(room.position, Vector2(solid, room.size.y)),
		LIST_TEXT: Rect2(room.position.x + margin, room.position.y, words - margin, room.size.y),
	}


## The big view's columns in `room_width` px: two where each keeps `COLUMN_MIN_WIDTH`, with the boards'
## margins where they fit and tighter ones where not. The solid part ends a tail right of the last column
## and fades; columns narrow before anything enters the fade.
static func big_fit(room_width: float, small: bool) -> Dictionary:
	var tail := text_inset(small)
	var usable := room_width - CARD_FADE
	var pad := Job.PAD_SIDE
	var gap := Job.COLUMN_GAP
	var column := (usable - pad - tail - gap) * 0.5
	if small or column < Job.COLUMN_MIN_WIDTH:
		pad = Job.PAD_SMALL_SIDE
		gap = Job.COLUMN_SMALL_GAP
		column = (usable - pad - tail - gap) * 0.5
	var two := column >= Job.COLUMN_MIN_WIDTH
	if not two:
		column = usable - pad - tail
	column = floorf(maxf(minf(column, Job.COLUMN_WIDTH), 0.0))
	var solid := pad + column + (gap + column if two else 0.0) + tail
	return {FIT_TWO: two, FIT_COLUMN: column, FIT_PAD: pad, FIT_GAP: gap, FIT_TAIL: tail,
		FIT_FADE: CARD_FADE, FIT_WIDTH: minf(solid + CARD_FADE, room_width)}


## `insets` maps a `Side` (`SIDE_LEFT` …) to the px reserved along that edge; a missing side is 0.
## `want` is the width the panel's row would take in one piece, 0 for none: the panel grows to hold it.
## `events_height` is the events block's height, and `corner` the size of what stands in the corner
## (the caller passes the orb alone when the small layout has the panel open). `card_open` is the detail
## card, `columns` whether the panel's subject has any, `events_foot` how far the events' glass fades below
## their rows.
static func compute(canvas: Vector2, insets: Dictionary, events_height: float, corner: Vector2,
		panel_open: bool, card_open: bool = false, columns: bool = true,
		events_foot: float = 0.0, big_open: bool = false, job: bool = false, band: bool = false,
		want: float = 0.0, list: bool = false) -> Dictionary:
	var small := is_small(canvas)
	var left := float(insets.get(SIDE_LEFT, 0.0))
	var top := float(insets.get(SIDE_TOP, 0.0))
	var open_room := Rect2(left, top,
		maxf(canvas.x - left - float(insets.get(SIDE_RIGHT, 0.0)), 0.0),
		maxf(canvas.y - top - float(insets.get(SIDE_BOTTOM, 0.0)), 0.0))
	# Everything but the map and a big view stands beside the list.
	var listed := list_rects(open_room) if list else {LIST: Rect2(), LIST_SOLID: Rect2(), LIST_TEXT: Rect2()}
	var room := open_room.grow_side(SIDE_LEFT, -(listed[LIST_SOLID] as Rect2).size.x)
	var lead := BESIDE_LIST_INSET if list else text_inset(small)

	var events := Rect2(room.position,
		Vector2(minf(EVENTS_WIDTH, room.size.x), minf(events_height, room.size.y)))

	# The panel is its text alone with no columns to show a painting over, and under an open card that has
	# no room above the whole panel.
	var card_needs_room := card_open and (small
		or room.size.y - PANEL_HEIGHT - events.size.y < CARD_MIN_HEIGHT)
	var strip := panel_open and (not columns or card_needs_room)
	var text_height := STRIP_TEXT_HEIGHT if panel_open and not columns \
		else (JOB_TEXT_HEIGHT if job and panel_open else TEXT_HEIGHT)
	var panel_height := minf(text_height + STRIP_LEAD if strip else PANEL_HEIGHT, room.size.y)
	var usual := minf(BAND_PANEL_WIDTH if band else PANEL_WIDTH, room.size.x)
	var panel := Rect2(room.position.x, room.end.y - panel_height, usual, panel_height)
	if want > 0.0:
		# Past its usual width it stops short of a corner that stands beside it.
		var beside := corner.x > 0.0 and not (small and room.end.y - panel_height - corner.y >= room.position.y)
		var widest := minf(BAND_PANEL_WIDTH, room.size.x - (corner.x if beside else 0.0))
		panel.size.x = clampf(lead + want + CARD_FADE, usual, maxf(widest, usual))
	var grown := panel.size.x > usual
	var heading_y := maxf(panel.end.y - text_height, panel.position.y)

	# The card never lies over the painting: it ends at the panel's top, or above a text-only panel.
	# (With the card shut and the panel filling the room, its rect is measured to the heading line.)
	var card_foot := heading_y - SHEET_GAP if strip or (not card_open and panel.position.y <= room.position.y) \
		else panel.position.y
	var card_fills := card_open and panel_open and card_foot - room.position.y < CARD_MIN_HEIGHT
	var panel_drawn := panel_open and not card_fills

	var corner_at := room.end - corner
	if small and panel_drawn:
		# Beside a tall panel docked along the top it stands over the painting, never over that panel.
		corner_at.y = maxf(panel.position.y - corner.y, room.position.y)
	var corner_rect := Rect2(corner_at.max(Vector2.ZERO), corner.min(canvas))

	var text_left := panel.position.x + lead
	var text_right := 0.0
	if small:
		text_right = minf(room.end.x - SMALL_TEXT_RIGHT, panel.end.x)
	else:
		var widest_text := BAND_TEXT_WIDTH if band else TEXT_WIDTH
		if grown:
			widest_text = maxf(widest_text, minf(want, BAND_TEXT_WIDTH))
		text_right = minf(text_left + widest_text, panel.end.x)
	# A panel that ends short of the room fades out there, and the words stop before the fade.
	if panel.end.x < room.end.x:
		text_right = minf(text_right, panel.end.x - CARD_FADE)
	# A corner that cannot stand above the words stands beside them.
	if corner.x > 0.0 and corner.y > 0.0 and corner_rect.end.y > heading_y:
		text_right = minf(text_right, corner_rect.position.x - TEXT_CORNER_GAP)
	var panel_text := Rect2(text_left, heading_y, maxf(text_right - text_left, 0.0),
		panel.end.y - heading_y)

	var sheet_foot := maxf(card_foot if panel_open else heading_y - SHEET_GAP, room.position.y)
	var sheet_top := maxf(minf(events.end.y, sheet_foot - CARD_MIN_HEIGHT), room.position.y)
	if card_fills:
		sheet_top = room.position.y
		sheet_foot = room.end.y
	var sheet := Rect2(room.position.x, sheet_top,
		minf(lead + CARD_TEXT_WIDTH + CARD_FADE, room.size.x), sheet_foot - sheet_top)

	# What hides the map: the events and their fading foot, an open card, and the panel's words. The painting
	# (`PANEL_HIDES`) hides a hex too, but only across the panel's own width, so it is a cover and not a cut.
	var clear_left := sheet.end.x if card_open else room.position.x
	var clear_top := events.end.y + (events_foot if events_height > 0.0 else 0.0)
	var hides_from := panel.position.y if panel_drawn and panel_height >= PANEL_HEIGHT else heading_y
	var clear_foot := heading_y if panel_drawn else room.end.y
	var clear := Rect2(clear_left, clear_top, maxf(room.end.x - clear_left, 0.0),
		maxf(clear_foot - clear_top, 0.0))
	var least := clear.size.max(CLEAR_MIN).min(canvas)
	clear = Rect2(clear.position.min(canvas - least).max(Vector2.ZERO), least)

	var big := Rect2()
	var fit := {}
	if big_open:
		# The big view stands over the list and where the panel, the card and the events would, so none of
		# them is drawn.
		fit = big_fit(open_room.size.x if small else maxf(open_room.size.x - corner.x, 0.0), small)
		big = Rect2(open_room.position, Vector2(float(fit[FIT_WIDTH]), open_room.size.y))
		events = Rect2(room.position, Vector2.ZERO)
		sheet = Rect2(room.position, Vector2.ZERO)
		card_fills = false
		var free := Rect2(big.end.x, room.position.y, maxf(open_room.end.x - big.end.x, 0.0),
			maxf(room.size.y - corner_rect.size.y, 0.0))
		var free_size := free.size.max(CLEAR_MIN).min(canvas)
		clear = Rect2(free.position.min(canvas - free_size).max(Vector2.ZERO), free_size)

	return {
		BIG: big,
		BIG_FIT: fit,
		ROOM: room,
		FRAME: room,
		LIST: listed[LIST],
		LIST_SOLID: listed[LIST_SOLID],
		LIST_TEXT: listed[LIST_TEXT],
		LEAD: lead,
		PANEL_HIDES: Rect2(panel.position.x, hides_from, panel.size.x, panel.end.y - hides_from),
		EVENTS: events,
		PANEL: panel,
		PANEL_TEXT: panel_text,
		CORNER: corner_rect,
		SHEET: sheet,
		CLEAR: clear,
		SMALL: small,
		CARD_FILLS: card_fills,
		CARD_OVER_EVENTS: card_open and not big_open and events.size.y > 0.0 and sheet_top < events.end.y,
	}


## `compute` with the corner built from its parts: `turn` (the orb) under `nav` (the small map and its rail),
## `separation` apart, either one ZERO when it is not in the corner. In the small layout with the panel drawn the
## small map is put away behind the word `Map` (`link`), shown only when `map_asked`; the word is offered only
## where the opened map stands wholly above the panel's words.
static func compose(canvas: Vector2, insets: Dictionary, events_height: float, nav: Vector2, turn: Vector2,
		separation: float, link: Vector2, map_asked: bool, panel_open: bool, card_open: bool = false,
		columns: bool = true, events_foot: float = 0.0, big_open: bool = false,
		job: bool = false, band: bool = false, want: float = 0.0, list: bool = false) -> Dictionary:
	if big_open:
		# The small layout gives the big view the whole room; elsewhere the corner stays as it is.
		var stands := Vector2.ZERO
		if not is_small(canvas):
			stands = Vector2(maxf(nav.x, turn.x), nav.y + turn.y + (separation if nav.y > 0.0 and turn.y > 0.0 else 0.0))
		var shut := compute(canvas, insets, 0.0, stands, false, false, columns, 0.0, true, false, false, 0.0, list)
		shut[MAP_OFFERED] = false
		shut[NAV_SHOWN] = not is_small(canvas) and nav.y > 0.0
		return shut
	# Where the words and the card stand, which the corner does not decide.
	var bare := compute(canvas, insets, events_height, Vector2.ZERO, panel_open, card_open, columns, events_foot,
		false, job, band, want, list)
	var covered := is_small(canvas) and panel_open and not bool(bare[CARD_FILLS]) and nav.y > 0.0
	var offered := false
	if covered:
		var full := nav.y + turn.y + separation + link.y
		offered = full <= (bare[PANEL_TEXT] as Rect2).position.y - (bare[ROOM] as Rect2).position.y
	var shown := nav.y > 0.0 and (not covered or (offered and map_asked))
	var corner := turn
	if shown:
		corner = Vector2(maxf(nav.x, turn.x), nav.y + turn.y + (separation if turn.y > 0.0 else 0.0))
	# The word stands in the corner's own room, above what is in it.
	if offered:
		corner = Vector2(maxf(corner.x, link.x), corner.y + link.y)
	var rects := compute(canvas, insets, events_height, corner, panel_open, card_open, columns, events_foot,
		false, job, band, want, list)
	rects[MAP_OFFERED] = offered
	rects[NAV_SHOWN] = shown
	return rects


static func is_small(canvas: Vector2) -> bool:
	return canvas.x < SMALL_BELOW.x or canvas.y < SMALL_BELOW.y
