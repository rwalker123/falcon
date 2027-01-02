extends Node

## **The layout maths, checked without a window**: `ScreenLayout`'s rectangles at every canvas the plan
## names, with the band panel on each edge, and `UiScaler`'s size rule. Run through
## `cargo xtask screen-layout-guard`; why each claim holds is in `.claude/rules/client/land-panel.md`.

const HALF_PIXEL := 0.5
const UiScalerScript := preload("res://src/scripts/ui_scaler.gd")
const TAG := "screen_layout_guard"
const FAIL_FORMAT := "%s: FAIL — %s"

const CANVASES: Array[Vector2] = [
	Vector2(1920, 1080), Vector2(1280, 800), Vector2(1280, 720), Vector2(3840, 1050),
	Vector2(2560, 1440),
	# A 1280x720 window's canvas: wider than the panel, and still the small layout.
	Vector2(1422, 800),
]
## The band panel: nowhere, on each edge, and folded on each edge.
const DOCK_SIDE := 440.0
const DOCK_LEVEL := 418.0
const DOCK_FOLDED := 46.0
const INSET_CASES: Array = [
	{},
	{SIDE_LEFT: DOCK_SIDE}, {SIDE_RIGHT: DOCK_SIDE},
	{SIDE_TOP: DOCK_LEVEL}, {SIDE_BOTTOM: DOCK_LEVEL},
	{SIDE_LEFT: DOCK_FOLDED}, {SIDE_RIGHT: DOCK_FOLDED},
	{SIDE_TOP: DOCK_FOLDED}, {SIDE_BOTTOM: DOCK_FOLDED},
]
## Events blocks (two rows and the link; one row in the small layout).
const EVENTS_NORMAL := 124.0
const EVENTS_SMALL := 86.0
## The corner's parts as the game draws them: the small map, the turn orb, the gap between them
## and the word `Map`.
const CORNER_NAV := Vector2(260, 250)
const CORNER_TURN := Vector2(116, 128)
const CORNER_GAP := 4.0
const MAP_WORD_SIZE := Vector2(36, 44)
## The panel with columns and without, and the detail card shut and open.
const PANEL_CASES: Array = [
	{"open": false, "card": false, "columns": true}, {"open": true, "card": false, "columns": true},
	{"open": true, "card": false, "columns": false}, {"open": true, "card": true, "columns": true},
	{"open": true, "card": true, "columns": false},
]
## A card lower than this cannot show a form; a room under it is all the card can have.
const CARD_USABLE := 300.0
const MIN_CLEAR := Vector2(320, 240)

const BASE := Vector2(1920, 1080)
## `[window, ui_scale, factor]`.
const FACTORS: Array = [
	[Vector2(1920, 1080), 1.0, 1.0],
	[Vector2(2560, 1440), 1.0, 1.0],
	[Vector2(3840, 2160), 1.5, 1.5],
	[Vector2(1280, 800), 1.0, 1.5],
	[Vector2(3840, 1050), 1.0, 1.0285714],
	[Vector2(1280, 720), 1.0, 1.35],
	[Vector2(1280, 800), 1.5, 1.5],
	[Vector2(1920, 1080), 1.5, 1.5],
	[Vector2(1920, 1080), 0.75, 0.75],
]
const FACTOR_TOLERANCE := 0.001

var _failures: int = 0
var _checks: int = 0


func _ready() -> void:
	_check_factors()
	for canvas in CANVASES:
		for insets: Dictionary in INSET_CASES:
			for state: Dictionary in PANEL_CASES:
				_check_layout(canvas, insets, state)
				_check_big(canvas, insets, state)
				_check_list(canvas, insets, state)
	print("%s: %s (%d checks)" % [TAG, "PASS" if _failures == 0 else "%d failure(s)" % _failures, _checks])
	get_tree().quit(0 if _failures == 0 else 1)


func _expect(ok: bool, message: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
		push_error(FAIL_FORMAT % [TAG, message])


func _check_factors() -> void:
	for row: Array in FACTORS:
		var got: float = UiScalerScript.factor_for(row[0], BASE, row[1])
		_expect(absf(got - float(row[2])) <= FACTOR_TOLERANCE,
			"factor_for(%s, %.2f) is %.4f, not %.4f" % [row[0], row[1], got, row[2]])


## The big view over the same states: inside the room, clear of the corner, the whole room when small,
## and nothing else drawn under it.
func _check_big(canvas: Vector2, insets: Dictionary, state: Dictionary) -> void:
	var small := ScreenLayout.is_small(canvas)
	var layout := ScreenLayout.compose(canvas, insets, EVENTS_SMALL if small else EVENTS_NORMAL,
		CORNER_NAV, CORNER_TURN, CORNER_GAP, MAP_WORD_SIZE, state["open"], state["card"],
		state["columns"], 0.0, true)
	var at := "%s insets %s %s big" % [canvas, insets, state]
	var screen := Rect2(Vector2.ZERO, canvas)
	var room: Rect2 = layout[ScreenLayout.ROOM]
	var big: Rect2 = layout[ScreenLayout.BIG]
	var corner_rect: Rect2 = layout[ScreenLayout.CORNER]
	var clear: Rect2 = layout[ScreenLayout.CLEAR]
	_expect(big.has_area() and room.encloses(big), "%s: big %s leaves the room %s" % [at, big, room])
	var fit: Dictionary = layout[ScreenLayout.BIG_FIT]
	var columns := float(fit[ScreenLayout.FIT_COLUMN])
	var solid := float(fit[ScreenLayout.FIT_PAD]) + columns + float(fit[ScreenLayout.FIT_TAIL])
	if bool(fit[ScreenLayout.FIT_TWO]):
		solid += columns + float(fit[ScreenLayout.FIT_GAP])
	_expect(big.size.x <= solid + float(fit[ScreenLayout.FIT_FADE]) + HALF_PIXEL,
		"%s: big %s is wider than what it holds (%.0f)" % [at, big, solid])
	_expect(solid + float(fit[ScreenLayout.FIT_FADE]) <= big.size.x + HALF_PIXEL or columns <= 0.0,
		"%s: columns %.0f reach into the fade of big %s" % [at, columns, big])
	if small:
		_expect(big.position.is_equal_approx(room.position) and is_equal_approx(big.size.y, room.size.y),
			"%s: big %s does not stand on the room %s" % [at, big, room])
		_expect(not bool(layout[ScreenLayout.NAV_SHOWN]), "%s: the small map stands under the big view" % at)
	else:
		_expect(not big.intersects(corner_rect), "%s: big %s meets the corner %s" % [at, big, corner_rect])
		_expect(screen.encloses(corner_rect), "%s: corner %s is not inside the canvas" % [at, corner_rect])
	_expect((layout[ScreenLayout.EVENTS] as Rect2).size == Vector2.ZERO
		and (layout[ScreenLayout.SHEET] as Rect2).size == Vector2.ZERO,
		"%s: events or card are still placed" % at)
	_expect(screen.encloses(clear) and clear.size.x >= MIN_CLEAR.x and clear.size.y >= MIN_CLEAR.y,
		"%s: clear %s is under %s" % [at, clear, MIN_CLEAR])


## The same states with the work list standing at the left: the list on the open room's left edge, everything
## else beside its solid part, and a big view over it.
func _check_list(canvas: Vector2, insets: Dictionary, state: Dictionary) -> void:
	var small := ScreenLayout.is_small(canvas)
	var events_height := EVENTS_SMALL if small else EVENTS_NORMAL
	var at := "%s insets %s %s list" % [canvas, insets, state]
	var screen := Rect2(Vector2.ZERO, canvas)
	for big_open in [false, true]:
		var layout := ScreenLayout.compose(canvas, insets, events_height, CORNER_NAV, CORNER_TURN, CORNER_GAP,
			MAP_WORD_SIZE, state["open"], state["card"], state["columns"], 0.0, big_open, false, false,
			0.0, true)
		var list: Rect2 = layout[ScreenLayout.LIST]
		var solid: Rect2 = layout[ScreenLayout.LIST_SOLID]
		var words: Rect2 = layout[ScreenLayout.LIST_TEXT]
		var room: Rect2 = layout[ScreenLayout.ROOM]
		var left := float(insets.get(SIDE_LEFT, 0.0))
		_expect(screen.encloses(list) and list.encloses(solid) and solid.encloses(words),
			"%s: the list's parts %s, %s, %s do not nest" % [at, list, solid, words])
		_expect(is_equal_approx(solid.position.x, left), "%s: the list %s is not at the left edge %.0f" % [at, solid, left])
		if big_open:
			var big: Rect2 = layout[ScreenLayout.BIG]
			_expect(big.position.x <= solid.position.x and big.end.x >= solid.end.x,
				"%s: big %s does not cover the list %s" % [at, big, solid])
			continue
		for key in [ScreenLayout.EVENTS, ScreenLayout.PANEL, ScreenLayout.SHEET, ScreenLayout.CLEAR]:
			var rect: Rect2 = layout[key]
			_expect(not rect.has_area() or rect.position.x >= solid.end.x - HALF_PIXEL,
				"%s: %s %s stands under the list %s" % [at, key, rect, solid])
		_expect(room.position.x >= solid.end.x - HALF_PIXEL, "%s: the room %s runs under the list" % [at, room])
		var clear: Rect2 = layout[ScreenLayout.CLEAR]
		_expect(clear.has_area() and screen.encloses(clear), "%s: no clear room beside the list (%s)" % [at, clear])


func _check_layout(canvas: Vector2, insets: Dictionary, state: Dictionary) -> void:
	var open: bool = state["open"]
	var card: bool = state["card"]
	var small := ScreenLayout.is_small(canvas)
	var events_height := EVENTS_SMALL if small else EVENTS_NORMAL
	var layout := ScreenLayout.compose(canvas, insets, events_height, CORNER_NAV, CORNER_TURN, CORNER_GAP,
		MAP_WORD_SIZE, open, card, state["columns"])
	var at := "%s insets %s %s" % [canvas, insets, state]
	var screen := Rect2(Vector2.ZERO, canvas)
	for key in [ScreenLayout.ROOM, ScreenLayout.EVENTS, ScreenLayout.PANEL, ScreenLayout.PANEL_TEXT,
			ScreenLayout.CORNER, ScreenLayout.SHEET, ScreenLayout.CLEAR]:
		var rect: Rect2 = layout[key]
		_expect(rect.size.x >= 0.0 and rect.size.y >= 0.0 and screen.encloses(rect),
			"%s: %s %s is not inside the canvas" % [at, key, rect])
	var panel: Rect2 = layout[ScreenLayout.PANEL]
	var text: Rect2 = layout[ScreenLayout.PANEL_TEXT]
	var corner_rect: Rect2 = layout[ScreenLayout.CORNER]
	var sheet: Rect2 = layout[ScreenLayout.SHEET]
	var clear: Rect2 = layout[ScreenLayout.CLEAR]
	var room: Rect2 = layout[ScreenLayout.ROOM]
	var fills: bool = layout[ScreenLayout.CARD_FILLS]
	_expect(room.encloses(panel), "%s: panel %s leaves the room %s" % [at, panel, room])
	if panel.end.x < room.end.x:
		_expect(text.end.x <= panel.end.x - ScreenLayout.CARD_FADE,
			"%s: the words %s reach the faded right edge of the panel %s" % [at, text, panel])
	_expect(panel.size.x <= ScreenLayout.PANEL_WIDTH and text.size.x > 0.0,
		"%s: panel %s, text %s" % [at, panel, text])
	if open and not fills:
		_expect(not text.intersects(corner_rect),
			"%s: panel text %s meets the corner %s" % [at, text, corner_rect])
	# The word stands in for the small map: only in the small layout, over an open panel.
	_expect(bool(layout[ScreenLayout.MAP_OFFERED]) == (small and open and not fills),
		"%s: `Map` offered %s" % [at, layout[ScreenLayout.MAP_OFFERED]])
	_expect(bool(layout[ScreenLayout.NAV_SHOWN]) != bool(layout[ScreenLayout.MAP_OFFERED]),
		"%s: the small map and its word stand in for each other" % at)
	if card:
		_expect(sheet.size.y >= minf(CARD_USABLE, room.size.y),
			"%s: the card %s is too low to use in %s" % [at, sheet, room])
		if not fills:
			_expect(sheet.end.y <= text.position.y,
				"%s: sheet %s meets the panel's heading line %.0f" % [at, sheet, text.position.y])
	_expect(clear.size.x >= MIN_CLEAR.x and clear.size.y >= MIN_CLEAR.y,
		"%s: clear %s is under %s" % [at, clear, MIN_CLEAR])
	_expect(bool(layout[ScreenLayout.SMALL]) == small, "%s: small flag" % at)
