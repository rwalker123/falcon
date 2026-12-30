class_name StoreRowView
extends Control

## **ONE STORES ROW** (Logistics L1, #1075), drawn in one pass: the good's art, its name, the bar (stock fill, goal line,
## hands tick), `have / goal` with a small trend arrow, the moved chip, the status words and a `›`. On a LEADER band the goal is
## a handle on the bar: drag it, or focus the row and use the arrow keys (Shift x5); the status reads `keep 15 turns · 75 food`
## while it is held and `goal_changed` fires on release. A press anywhere else on the row opens the Supply sheet for the good.
## Hovering the bar answers by position: the handle says its goal, a kit's hands tick says what the workers need, anywhere else
## the row's sentence. Everything is `HudStoresVocab`'s (words, sizes, bar scale); the row owns no state but the drag.
##
## **THE BAR GIVES, NOTHING ELSE DOES.** The name column is the tab's one width (measured by `StoreRowView.measure`, with every other column, over all the tab's rows); where the
## row runs out of room the bar narrows (to `BAR_MIN_WIDTH`), never the name, the figures or the status word.

signal opened(good: String)
signal goal_changed(good: String, value: int)

var _row: Dictionary = {}
var _leader := false
var _names: Dictionary = {}
var _count_names: Dictionary = {}
var _moved_text := ""
## The row's right-hand cells (`HudStoresVocab.row_cells`): number + icon, with their hovers.
var _cells: Array = []
## The tab's shared column widths (`measure`): `{name, have, moved, status}`.
var _cols: Dictionary = {}
var _icon: Texture2D = null
var _scale := 1.0
## `-1` when no handle is held, else the value (turns or units) the handle is on.
var _held_value := -1
var _dragging := false
var _focused := false
## Does a press on the row go anywhere (`SupplyController.row_leads`)? A row that leads nowhere draws no `›`, takes no pointer cursor
## and does nothing on click / Enter; its goal handle, tooltip and keys are unchanged.
var _leads := true

func setup(row: Dictionary, leader: bool, names: Dictionary, moved_text: String, moved_tip: String,
		maker_name: String = HudFormat.ANOTHER_BAND_NAME, columns: Dictionary = {},
		count_names: Dictionary = {}, leads: bool = true) -> void:
	_row = row
	_leads = leads
	_leader = leader
	_names = names
	_count_names = count_names
	_moved_text = moved_text
	_cells = HudStoresVocab.row_cells(row, moved_text, moved_tip, maker_name)
	_cols = columns if not columns.is_empty() else measure([row], leader, names, {String(row.get("good", "")): moved_text})
	_icon = ProductionWidgets.icon_for(String(row.get("good", "")))
	_scale = HudStoresVocab.bar_scale(row, leader)
	custom_minimum_size = Vector2(0.0, HudStoresVocab.ROW_HEIGHT)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = _rest_cursor()
	focus_mode = Control.FOCUS_ALL if leader else Control.FOCUS_NONE
	var tip := HudStoresVocab.tip_text(row, names, maker_name)
	if moved_tip != "":
		tip += " · this turn: " + moved_tip
	tooltip_text = tip
	set_meta("store_good", String(row.get("good", "")))
	focus_entered.connect(func() -> void:
		_focused = true
		queue_redraw())
	focus_exited.connect(func() -> void:
		_focused = false
		_held_value = -1
		queue_redraw())

func leads() -> bool:
	return _leads

func _rest_cursor() -> Control.CursorShape:
	return Control.CURSOR_POINTING_HAND if _leads else Control.CURSOR_ARROW

func good() -> String:
	return String(_row.get("good", ""))

func held_value() -> int:
	return _held_value

const COL_NAME := "name"
const COL_HAVE := "have"
const COL_MOVED := "moved"
const COL_STATUS := "status"
## The `+12 in stores nearby` beside the stock; `0` wide when no row of the tab has one.
const COL_NEAR := "near"
## The rain cloud of a good wearing out in the open, the first column after the figures; `0` wide when no row of the tab has one.
const COL_WEARING := "wearing"

## `have / goal` (a leader band's rows, the goal following the handle while it is held) or `have / hands` (a chiefless band has no
## goals, so its kit rows keep the hands the kit must reach); `have` alone where the row states no second figure. `goal_units` is
## the held goal in units, or `-1` when no handle is held.
static func figure_for(row: Dictionary, leader: bool, goal_units: float = -1.0) -> String:
	var have := str(int(floorf(float(row.get("stock", 0.0)))))
	var second := ""
	if leader:
		if float(row.get("goal", 0.0)) > 0.0 or goal_units >= 0.0:
			second = str(int(roundf(goal_units if goal_units >= 0.0 else float(row.get("goal", 0.0)))))
	elif HudStoresVocab.is_kit(row):
		second = str(int(roundf(float(row.get("hands", 0.0)))))
	return have if second == "" else "%s / %s" % [have, second]

func figure_text() -> String:
	return figure_for(_row, _leader, _goal_units() if _held_value >= 0 else -1.0)

## **THE TAB'S COLUMNS, measured once over every drawn row** and handed to each, so figures, handles and status words line up and two
## bars compare: `{name, have, moved, status}` (all px). `name` is the widest title (held between the vocab's bounds); `have` the
## widest figure plus the trend arrow; `moved` the widest chip / queued word, `0` when no row shows one (its gap goes with it);
## `status` the widest status as it would read joined with what is being made. `chips` is `{good: chip text}`.
static func measure(rows: Array, leader: bool, names: Dictionary, chips: Dictionary) -> Dictionary:
	var font := ThemeDB.fallback_font
	var small := HudStoresVocab.SMALL_FONT_SIZE
	var name_w := 0.0
	var have_w := 0.0
	var moved_w := 0.0
	var status_w := 0.0
	var near_w := 0.0
	var wearing_w := 0.0
	for row_variant in rows:
		var row: Dictionary = row_variant
		var good := String(row.get("good", ""))
		name_w = maxf(name_w, BandStoresView.title_width(HudStoresVocab.good_title(good, names)))
		have_w = maxf(have_w, font.get_string_size(figure_for(row, leader), HORIZONTAL_ALIGNMENT_LEFT, -1.0, small).x)
		var cells := HudStoresVocab.row_cells(row, String(chips.get(good, "")))
		wearing_w = maxf(wearing_w, StoreCellIcons.cells_width(HudStoresVocab.cells_in(cells, HudStoresVocab.SLOT_WEARING), font, small))
		near_w = maxf(near_w, StoreCellIcons.cells_width(HudStoresVocab.cells_in(cells, HudStoresVocab.SLOT_NEAR), font, small))
		moved_w = maxf(moved_w, StoreCellIcons.cells_width(HudStoresVocab.cells_in(cells, HudStoresVocab.SLOT_MOVED), font, small))
		status_w = maxf(status_w, StoreCellIcons.cells_width(HudStoresVocab.cells_in(cells, HudStoresVocab.SLOT_STATUS), font, small))
	return {COL_NAME: clampf(name_w, HudStoresVocab.NAME_WIDTH_MIN, HudStoresVocab.NAME_WIDTH_MAX),
		COL_HAVE: have_w + HudStoresVocab.TREND_GAP + HudStoresVocab.TREND_HALF_WIDTH * 2.0,
		COL_WEARING: wearing_w, COL_NEAR: near_w, COL_MOVED: moved_w, COL_STATUS: status_w}

## Does the row's layout hold at its current width: the bar at or above its minimum, and the status column ending inside the row?
func fits() -> bool:
	var g := _geometry()
	var right := float(g["status_x"]) + float(_cols[COL_STATUS]) + float(HudStoresVocab.ROW_CELL_GAP) + HudStoresVocab.CHEVRON_WIDTH
	return right <= size.x and float(g["bar_w_wanted"]) >= HudStoresVocab.BAR_MIN_WIDTH \
		and float(_cols[COL_NAME]) >= BandStoresView.title_width(HudStoresVocab.good_title(good(), _names))

# ---- Layout -----------------------------------------------------------------------------------------------

func _font() -> Font:
	return get_theme_default_font()

## Where each cell starts: `{bar_x, bar_w, have_x, wearing_x, near_x, moved_x, status_x}`. Every width but the bar's is the tab's shared column; the bar
## takes what the columns leave, between `BAR_MIN_WIDTH` and `BAR_WIDTH`, so every row of the tab has the same bar and nothing here
## reads the held handle, so the bar never moves under the pointer. `bar_w_wanted` is the unclamped room.
func _geometry() -> Dictionary:
	var gap := float(HudStoresVocab.ROW_CELL_GAP)
	var moved_w := float(_cols[COL_MOVED])
	var moved_block := moved_w + gap if moved_w > 0.0 else 0.0
	var wearing_w := float(_cols.get(COL_WEARING, 0.0))
	var wearing_block := wearing_w + gap if wearing_w > 0.0 else 0.0
	var near_w := float(_cols.get(COL_NEAR, 0.0))
	var near_block := near_w + gap if near_w > 0.0 else 0.0
	var bar_x := float(HudStoresVocab.ROW_PADDING) + HudStoresVocab.ICON_SIZE + gap + float(_cols[COL_NAME]) + gap
	var after_bar := gap + float(_cols[COL_HAVE]) + gap + wearing_block + near_block + moved_block + float(_cols[COL_STATUS]) + gap + HudStoresVocab.CHEVRON_WIDTH
	var wanted := size.x - bar_x - after_bar
	var bar_w := clampf(wanted, HudStoresVocab.BAR_MIN_WIDTH, HudStoresVocab.BAR_WIDTH)
	var have_x := bar_x + bar_w + gap
	var wearing_x := have_x + float(_cols[COL_HAVE]) + gap
	var near_x := wearing_x + wearing_block
	var moved_x := near_x + near_block
	return {"bar_x": bar_x, "bar_w": bar_w, "bar_w_wanted": wanted, "have_x": have_x, "wearing_x": wearing_x, "near_x": near_x, "moved_x": moved_x,
		"status_x": moved_x + moved_block}

## Where the words in the status slot start. At rest, the status column. While a handle is held and its `keep ...` words would run
## past the row: the moved column's left edge, and where even that is not room, flush to the row's right edge (the `›` is not drawn
## while held), so the words are never cut and nothing else on the row moves.
func status_origin_x() -> float:
	var g := _geometry()
	if _held_value < 0:
		return float(g["status_x"])
	var words := _held_words_width()
	var right := size.x - float(HudStoresVocab.ROW_PADDING)
	if float(g["status_x"]) + words <= right:
		return float(g["status_x"])
	if float(g["moved_x"]) + words <= right:
		return float(g["moved_x"])
	return right - words

func _held_words_width() -> float:
	return _font().get_string_size(HudStoresVocab.keep_text(_row, maxi(_held_value, 0), _names), HORIZONTAL_ALIGNMENT_LEFT, -1.0,
		HudStoresVocab.SMALL_FONT_SIZE).x

## The right edge of the `keep ...` words while held (for the "never cut" check).
func held_words_right() -> float:
	return status_origin_x() + _held_words_width()

func _bar_rect() -> Rect2:
	var g := _geometry()
	return Rect2(float(g["bar_x"]), (size.y - HudStoresVocab.BAR_HEIGHT) * 0.5, float(g["bar_w"]), HudStoresVocab.BAR_HEIGHT)

func _px(units: float) -> float:
	return float(_geometry()["bar_w"]) * clampf(units / _scale, 0.0, 1.0)

## What the handle is at right now, in units: the held value, else the wire's goal.
func _goal_units() -> float:
	if _held_value >= 0:
		return HudStoresVocab.units_of(_row, _held_value)
	return float(_row.get("goal", 0.0))

func _current_value() -> int:
	return _held_value if _held_value >= 0 else int(_row.get("goal_value", 0))

## A mark standing `units` along the bar, as a hit rect: the mark's own width plus `MARK_HIT_SLOP` either side, the bar's
## height plus the overhang and the slop.
func _mark_hit_rect(units: float, width: float) -> Rect2:
	var rect := _bar_rect()
	var half := width * 0.5 + HudStoresVocab.MARK_HIT_SLOP
	var pad := HudStoresVocab.GOAL_HANDLE_OVERHANG + HudStoresVocab.MARK_HIT_SLOP
	return Rect2(rect.position.x + _px(units) - half, rect.position.y - pad, half * 2.0, rect.size.y + pad * 2.0)

func _over_handle(pos: Vector2) -> bool:
	return _leader and _mark_hit_rect(_goal_units(), HudStoresVocab.GOAL_HANDLE_WIDTH).has_point(pos)

func _over_hands_tick(pos: Vector2) -> bool:
	var hands := float(_row.get("hands", 0.0))
	return HudStoresVocab.is_kit(_row) and hands > 0.0 and _mark_hit_rect(hands, HudStoresVocab.HANDS_TICK_WIDTH).has_point(pos)

## The cells with where each sits: `[{cell, rect}]` (the rect spans the row's height, so a hover lands anywhere on the pair). While a
## handle is held the status slot is the `keep ...` words, which have no cells.
func cell_rects() -> Array:
	var g := _geometry()
	var font := _font()
	var small := HudStoresVocab.SMALL_FONT_SIZE
	var out: Array = []
	var starts := {HudStoresVocab.SLOT_WEARING: g["wearing_x"], HudStoresVocab.SLOT_NEAR: g["near_x"],
		HudStoresVocab.SLOT_MOVED: g["moved_x"], HudStoresVocab.SLOT_STATUS: g["status_x"]}
	for slot in starts:
		if slot == HudStoresVocab.SLOT_STATUS and _held_value >= 0:
			continue
		var x := float(starts[slot])
		for cell in HudStoresVocab.cells_in(_cells, slot):
			var width := StoreCellIcons.cell_width(cell as Dictionary, font, small)
			out.append({"cell": cell, "rect": Rect2(x, 0.0, width, size.y)})
			x += width + HudStoresVocab.CELL_PAIR_GAP
	return out

## The row's cells as data (what is drawn).
func cells() -> Array:
	return _cells

func _cell_at(pos: Vector2) -> Dictionary:
	for entry in cell_rects():
		if (entry["rect"] as Rect2).has_point(pos):
			return entry["cell"]
	return {}

## Where the trend arrow is drawn (row-local), `Rect2()` when there is none.
func trend_rect() -> Rect2:
	if HudStoresVocab.trend(_row) == 0:
		return Rect2()
	var small := HudStoresVocab.SMALL_FONT_SIZE
	var x := float(_geometry()["have_x"]) + _font().get_string_size(figure_text(), HORIZONTAL_ALIGNMENT_LEFT, -1.0, small).x + HudStoresVocab.TREND_GAP
	return Rect2(x, 0.0, HudStoresVocab.TREND_HALF_WIDTH * 2.0, size.y)

## The hover, by position (the handle outranks the tick when both are under the pointer).
func _get_tooltip(at_position: Vector2) -> String:
	if _over_handle(at_position):
		return HudStoresVocab.handle_tip(_row, _current_value(), _names, _count_names)
	if _over_hands_tick(at_position):
		return HudStoresVocab.hands_tip(_row, _names, _count_names)
	var over := _cell_at(at_position)
	if not over.is_empty():
		return String(over["tip"])
	if trend_rect().has_point(at_position):
		return HudStoresVocab.trend_tip(_row)
	if HudStoresVocab.has_open(_row) and _bar_rect().grow(HudStoresVocab.GOAL_HANDLE_OVERHANG).has_point(at_position):
		return HudStoresVocab.split_tip(_row)
	return tooltip_text

## A leader row's handle takes the horizontal-resize cursor; the rest of the row is a pointing hand where the row leads somewhere. `get_cursor_shape` is not
## overridable from script, so the row's default shape follows the pointer instead.
func _follow_cursor(pos: Vector2) -> void:
	mouse_default_cursor_shape = Control.CURSOR_HSIZE if _dragging or _over_handle(pos) else _rest_cursor()

# ---- Drawing ----------------------------------------------------------------------------------------------

func _draw() -> void:
	var font := _font()
	var fs := HudStoresVocab.ROW_FONT_SIZE
	var small := HudStoresVocab.SMALL_FONT_SIZE
	var mid := size.y * 0.5
	var baseline := mid + float(fs) * 0.35
	var gap := float(HudStoresVocab.ROW_CELL_GAP)
	var held := _held_value >= 0
	var lit := held or _focused
	var g := _geometry()
	draw_rect(Rect2(Vector2.ZERO, size), Color(HudStyle.INK, 0.06 if lit else 0.0))
	var x := float(HudStoresVocab.ROW_PADDING)
	_draw_icon(Vector2(x, mid))
	x += HudStoresVocab.ICON_SIZE + gap
	draw_string(font, Vector2(x, baseline), HudStoresVocab.good_title(good(), _names), HORIZONTAL_ALIGNMENT_LEFT,
		-1.0, fs, HudStyle.INK)
	_draw_bar()
	var have_text := figure_text()
	draw_string(font, Vector2(float(g["have_x"]), baseline), have_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, small, HudStyle.INK_DIM)
	_draw_trend(Vector2(float(g["have_x"]) + font.get_string_size(have_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, small).x
		+ HudStoresVocab.TREND_GAP, mid))
	if not held:
		for entry in cell_rects():
			var rect: Rect2 = entry["rect"]
			StoreCellIcons.draw_cell(self, entry["cell"], rect.position.x, mid, font, small)
	else:
		# While a handle is held the status slot is the sentence being read: `keep 15 turns · 75 food`, in words.
		var status_x := float(g["status_x"])
		var status_origin := status_origin_x()
		for entry in cell_rects():
			if String((entry["cell"] as Dictionary)["slot"]) == HudStoresVocab.SLOT_MOVED and status_origin < status_x:
				continue
			var rect: Rect2 = entry["rect"]
			StoreCellIcons.draw_cell(self, entry["cell"], rect.position.x, mid, font, small)
		draw_string(font, Vector2(status_origin, baseline), HudStoresVocab.keep_text(_row, _held_value, _names),
			HORIZONTAL_ALIGNMENT_LEFT, -1.0, small, HudStyle.SIGNAL)
	if not held and _leads:
		draw_string(font, Vector2(size.x - HudStoresVocab.CHEVRON_WIDTH, baseline), HudStoresVocab.CHEVRON,
			HORIZONTAL_ALIGNMENT_LEFT, HudStoresVocab.CHEVRON_WIDTH, fs, HudStyle.INK_FAINT)

## The good's art in its box at `origin` (left, vertical centre), or a small faint dot where the good has none.
func _draw_icon(origin: Vector2) -> void:
	var box := HudStoresVocab.ICON_SIZE
	if _icon == null:
		draw_circle(origin + Vector2(box * 0.5, 0.0), box * HudStoresVocab.NO_ART_DOT_FRACTION,
			Color(HudStyle.INK_DIM, HudStoresVocab.NO_ART_DOT_ALPHA))
		return
	var texture_size := _icon.get_size()
	var fit := minf(box / maxf(texture_size.x, 1.0), box / maxf(texture_size.y, 1.0))
	var drawn := texture_size * fit
	draw_texture_rect(_icon, Rect2(origin + Vector2((box - drawn.x) * 0.5, -drawn.y * 0.5), drawn), false)

## A small triangle at `at` (left edge, vertical centre): up when the forecast stands `TREND_MIN_UNITS` above the stock, down
## when that far below, none otherwise.
func _draw_trend(at: Vector2) -> void:
	var trend := HudStoresVocab.trend(_row)
	if trend == 0:
		return
	var ink := HudStoresVocab.trend_color(_row)
	var half := HudStoresVocab.TREND_HALF_WIDTH
	var tall := HudStoresVocab.TREND_HEIGHT * 0.5
	var cx := at.x + half
	if trend > 0:
		draw_colored_polygon(PackedVector2Array([Vector2(cx - half, at.y + tall), Vector2(cx + half, at.y + tall),
			Vector2(cx, at.y - tall)]), ink)
	else:
		draw_colored_polygon(PackedVector2Array([Vector2(cx - half, at.y - tall), Vector2(cx + half, at.y - tall),
			Vector2(cx, at.y + tall)]), ink)

func _draw_bar() -> void:
	var rect := _bar_rect()
	draw_rect(rect, HudStyle.LINE_SOFT)
	var short := HudStoresVocab.is_short(_row)
	var fill := HudStoresVocab.status_color(_row) if short else HudStyle.INK_FAINT
	var stock_px := _px(float(_row.get("stock", 0.0)))
	# A material or kit row with goods in the open draws two tones: the safe part, then the part wearing out.
	var open_px := _px(HudStoresVocab.open_units(_row))
	if open_px > 0.0:
		# The safe part is the calm ink whatever the row's status, so the open part's muted amber is always a second tone.
		fill = HudStyle.INK_DIM
	draw_rect(Rect2(rect.position, Vector2(stock_px - open_px, rect.size.y)), fill)
	if open_px > 0.0:
		draw_rect(Rect2(rect.position + Vector2(stock_px - open_px, 0.0), Vector2(open_px, rect.size.y)), HudStoresVocab.open_tone())
	var hands := float(_row.get("hands", 0.0))
	if HudStoresVocab.is_kit(_row) and hands > 0.0:
		var hx := rect.position.x + _px(hands)
		draw_rect(Rect2(hx - HudStoresVocab.HANDS_TICK_WIDTH * 0.5, rect.position.y - 2.0,
			HudStoresVocab.HANDS_TICK_WIDTH, rect.size.y + 4.0), HudStyle.INFO)
	if _leader:
		var gx := rect.position.x + _px(_goal_units())
		var lit := _held_value >= 0 or _focused
		var color := HudStoresVocab.GRIP_LIT if not lit else HudStyle.SIGNAL
		draw_rect(Rect2(gx - HudStoresVocab.GOAL_HANDLE_WIDTH * 0.5, rect.position.y - HudStoresVocab.GOAL_HANDLE_OVERHANG,
			HudStoresVocab.GOAL_HANDLE_WIDTH, rect.size.y + 2.0 * HudStoresVocab.GOAL_HANDLE_OVERHANG), color)
	elif float(_row.get("goal", 0.0)) > 0.0:
		var lx := rect.position.x + _px(float(_row.get("goal", 0.0)))
		draw_rect(Rect2(lx - HudStoresVocab.GOAL_LINE_WIDTH * 0.5, rect.position.y - 2.0,
			HudStoresVocab.GOAL_LINE_WIDTH, rect.size.y + 4.0), HudStyle.INK)

# ---- Input ------------------------------------------------------------------------------------------------

func _on_bar(pos: Vector2) -> bool:
	var rect := _bar_rect().grow(HudStoresVocab.GOAL_HANDLE_OVERHANG * 2.0)
	return rect.has_point(pos)

func _drag_to(pos: Vector2) -> void:
	var rect := _bar_rect()
	var frac := clampf((pos.x - rect.position.x) / rect.size.x, 0.0, 1.0)
	var value := HudStoresVocab.value_at(_row, frac * _scale)
	if value != _held_value:
		_held_value = value
		queue_redraw()

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		var button := event as InputEventMouseButton
		if button.pressed:
			if _leader and _on_bar(button.position):
				_dragging = true
				grab_focus()
				_drag_to(button.position)
			elif _leads:
				opened.emit(good())
			accept_event()
		elif _dragging:
			_dragging = false
			_commit()
			accept_event()
	elif event is InputEventMouseMotion:
		_follow_cursor((event as InputEventMouseMotion).position)
		if _dragging:
			_drag_to((event as InputEventMouseMotion).position)
			accept_event()
	elif event is InputEventKey and _leader and _focused and (event as InputEventKey).pressed:
		_handle_key(event as InputEventKey)

## Keyboard access to the goal handle (a focused leader row only): arrows step, Shift takes the coarse step.
func _handle_key(key: InputEventKey) -> void:
	var delta := 0
	match key.keycode:
		KEY_RIGHT, KEY_UP:
			delta = 1
		KEY_LEFT, KEY_DOWN:
			delta = -1
		KEY_ENTER, KEY_SPACE:
			if _leads:
				opened.emit(good())
			accept_event()
			return
	if delta != 0:
		var step := HudStoresVocab.KEY_STEP_SHIFT if key.shift_pressed else HudStoresVocab.KEY_STEP
		var floor_value := HudStoresVocab.KIT_GOAL_MIN if HudStoresVocab.is_kit(_row) else HudStoresVocab.GOAL_MIN
		_held_value = maxi(_current_value() + delta * step, floor_value)
		_commit()
		accept_event()

func _commit() -> void:
	queue_redraw()
	if _held_value >= 0 and _held_value != int(_row.get("goal_value", 0)):
		goal_changed.emit(good(), _held_value)
	if _dragging:
		return
	# The handle keeps its place until the snapshot lands (the row is rebuilt then); a key press leaves it held too.
