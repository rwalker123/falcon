class_name StoreRowView
extends Control

## **ONE STORES ROW** (Logistics L1, #1075), drawn in one pass: dot, name, the bar (stock fill, forecast marker, goal line,
## hands tick), `have / goal`, the moved chip, the status words and a `›`. On a LEADER band the goal is a handle on the bar:
## drag it, or focus the row and use the arrow keys (Shift x5); the status reads `keep 15 turns · 75 food` while it is held
## and `goal_changed` fires on release. A press anywhere else on the row opens the Supply sheet for the good.
## Everything is `HudStoresVocab`'s (words, sizes, bar scale); the row owns no state but the drag.

signal opened(good: String)
signal goal_changed(good: String, value: int)

var _row: Dictionary = {}
var _leader := false
var _names: Dictionary = {}
var _moved_text := ""
var _scale := 1.0
## `-1` when no handle is held, else the value (turns or units) the handle is on.
var _held_value := -1
var _dragging := false
var _focused := false

func setup(row: Dictionary, leader: bool, names: Dictionary, moved_text: String, moved_tip: String,
		maker_name: String = HudFormat.ANOTHER_BAND_NAME) -> void:
	_row = row
	_leader = leader
	_names = names
	_moved_text = moved_text
	_scale = HudStoresVocab.bar_scale(row, leader)
	custom_minimum_size = Vector2(0.0, HudStoresVocab.ROW_HEIGHT)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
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

func good() -> String:
	return String(_row.get("good", ""))

func held_value() -> int:
	return _held_value

## The bar's left edge in this control's space.
func _bar_x() -> float:
	return HudStoresVocab.ROW_PADDING + HudStoresVocab.DOT_SIZE + HudStoresVocab.ROW_CELL_GAP \
		+ HudStoresVocab.NAME_WIDTH + HudStoresVocab.ROW_CELL_GAP

func _bar_rect() -> Rect2:
	return Rect2(_bar_x(), (size.y - HudStoresVocab.BAR_HEIGHT) * 0.5, HudStoresVocab.BAR_WIDTH, HudStoresVocab.BAR_HEIGHT)

func _px(units: float) -> float:
	return HudStoresVocab.BAR_WIDTH * clampf(units / _scale, 0.0, 1.0)

## What the handle is at right now, in units: the held value, else the wire's goal.
func _goal_units() -> float:
	if _held_value >= 0:
		return HudStoresVocab.units_of(_row, _held_value)
	return float(_row.get("goal", 0.0))

func _current_value() -> int:
	return _held_value if _held_value >= 0 else int(_row.get("goal_value", 0))

func _draw() -> void:
	var font := get_theme_default_font()
	var fs := HudStoresVocab.ROW_FONT_SIZE
	var small := HudStoresVocab.SMALL_FONT_SIZE
	var mid := size.y * 0.5
	var baseline := mid + float(fs) * 0.35
	var gap := float(HudStoresVocab.ROW_CELL_GAP)
	var held := _held_value >= 0
	var lit := held or _focused
	draw_rect(Rect2(Vector2.ZERO, size), Color(HudStyle.INK, 0.06 if lit else 0.0))
	var x := float(HudStoresVocab.ROW_PADDING)
	draw_circle(Vector2(x + HudStoresVocab.DOT_SIZE * 0.5, mid), HudStoresVocab.DOT_SIZE * 0.5, HudStoresVocab.good_color(_row))
	x += HudStoresVocab.DOT_SIZE + gap
	draw_string(font, Vector2(x, baseline), HudStoresVocab.good_title(good(), _names), HORIZONTAL_ALIGNMENT_LEFT,
		HudStoresVocab.NAME_WIDTH, fs, HudStyle.INK)
	x += HudStoresVocab.NAME_WIDTH + gap
	_draw_bar()
	x += HudStoresVocab.BAR_WIDTH + gap
	var have := str(int(floorf(float(_row.get("stock", 0.0)))))
	var second := ""
	if HudStoresVocab.is_kit(_row):
		second = str(int(roundf(float(_row.get("hands", 0.0)))))
	elif _leader and (float(_row.get("goal", 0.0)) > 0.0 or held):
		second = str(int(roundf(_goal_units())))
	var have_text := have if second == "" else "%s / %s" % [have, second]
	draw_string(font, Vector2(x, baseline), have_text, HORIZONTAL_ALIGNMENT_LEFT, HudStoresVocab.HAVE_WIDTH, small, HudStyle.INK_DIM)
	x += HudStoresVocab.HAVE_WIDTH + gap
	# **A QUEUED MOVE OUTRANKS BOTH** last turn's `+1` chip and the making count for this slot (`HudStoresVocab.queued_text`); the slot
	# widens to hold it, so `1 coming` reads at every dock width, and the other two stay on the tooltip.
	var queued := HudStoresVocab.queued_text(_row) if _held_value < 0 else ""
	var making_in_moved := false
	if queued == "" and _moved_text == "" and HudStoresVocab.making_of(_row) > 0 and _held_value < 0:
		var joined_width := font.get_string_size(HudStoresVocab.status_with_making(_row), HORIZONTAL_ALIGNMENT_LEFT, -1.0, small).x
		var status_room := size.x - (x + HudStoresVocab.MOVED_WIDTH + gap) - HudStoresVocab.CHEVRON_WIDTH - gap
		var bare_width := font.get_string_size(HudStoresVocab.status_text(_row), HORIZONTAL_ALIGNMENT_LEFT, -1.0, small).x
		var making_width_need := font.get_string_size(HudStoresVocab.making_text(_row), HORIZONTAL_ALIGNMENT_LEFT, -1.0, small).x
		var room_after := status_room - maxf(making_width_need - HudStoresVocab.MOVED_WIDTH, 0.0)
		# The bare status must stay whole: where it cannot, the count reads on the tooltip alone.
		making_in_moved = joined_width > status_room and bare_width <= room_after
	if queued != "":
		var queued_width := font.get_string_size(queued, HORIZONTAL_ALIGNMENT_LEFT, -1.0, small).x
		draw_string(font, Vector2(x, baseline), queued, HORIZONTAL_ALIGNMENT_LEFT, queued_width, small,
			HudStyle.HEALTHY if HudStoresVocab.coming_of(_row) > 0 and not HudStoresVocab.is_covered(_row) else HudStyle.INK_DIM)
		x += maxf(queued_width - HudStoresVocab.MOVED_WIDTH, 0.0)
	elif making_in_moved:
		var making := HudStoresVocab.making_text(_row)
		var making_width := font.get_string_size(making, HORIZONTAL_ALIGNMENT_LEFT, -1.0, small).x
		draw_string(font, Vector2(x, baseline), making, HORIZONTAL_ALIGNMENT_LEFT, making_width, small, HudStyle.INK_DIM)
		x += maxf(making_width - HudStoresVocab.MOVED_WIDTH, 0.0)
	elif _moved_text != "":
		draw_string(font, Vector2(x, baseline), _moved_text, HORIZONTAL_ALIGNMENT_LEFT, HudStoresVocab.MOVED_WIDTH, small,
			HudStyle.HEALTHY if _moved_text.begins_with("+") else HudStyle.INK_DIM)
	x += HudStoresVocab.MOVED_WIDTH + gap
	var status := HudStoresVocab.keep_text(_row, _held_value, _names) if held else HudStoresVocab.status_text(_row)
	if not held and HudStoresVocab.making_of(_row) > 0:
		status = _status_with_making(font, status, size.x - x - HudStoresVocab.CHEVRON_WIDTH - gap, small)
	var ink := HudStyle.SIGNAL if held else HudStoresVocab.status_color(_row)
	draw_string(font, Vector2(x, baseline), status, HORIZONTAL_ALIGNMENT_LEFT,
		size.x - x - HudStoresVocab.CHEVRON_WIDTH - gap, small, ink)
	draw_string(font, Vector2(size.x - HudStoresVocab.CHEVRON_WIDTH, baseline), HudStoresVocab.CHEVRON,
		HORIZONTAL_ALIGNMENT_LEFT, HudStoresVocab.CHEVRON_WIDTH, fs, HudStyle.INK_FAINT)

## `short 3 · 2 being made` where the status cell holds it, else the bare status (the making count then reads on the
## row's tooltip and in the second slot, which `_draw` has already filled or left empty).
func _status_with_making(font: Font, status: String, room: float, font_size: int) -> String:
	var joined := HudStoresVocab.status_with_making(_row)
	if font.get_string_size(joined, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size).x <= room:
		return joined
	return status

func _draw_bar() -> void:
	var rect := _bar_rect()
	draw_rect(rect, HudStyle.LINE_SOFT)
	var short := HudStoresVocab.is_short(_row)
	var fill := HudStoresVocab.status_color(_row) if short else HudStyle.INK_FAINT
	var stock_px := _px(float(_row.get("stock", 0.0)))
	draw_rect(Rect2(rect.position, Vector2(stock_px, rect.size.y)), fill)
	# The forecast: a triangle hung under the bar where the stock is expected to stand.
	var fx := rect.position.x + _px(float(_row.get("forecast", 0.0)))
	var top := rect.end.y
	draw_colored_polygon(PackedVector2Array([
		Vector2(fx - HudStoresVocab.FORECAST_HALF_WIDTH, top),
		Vector2(fx + HudStoresVocab.FORECAST_HALF_WIDTH, top),
		Vector2(fx, top + HudStoresVocab.FORECAST_DROP)]), HudStyle.INK_DIM)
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
	var frac := clampf((pos.x - _bar_x()) / HudStoresVocab.BAR_WIDTH, 0.0, 1.0)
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
			else:
				opened.emit(good())
			accept_event()
		elif _dragging:
			_dragging = false
			_commit()
			accept_event()
	elif event is InputEventMouseMotion and _dragging:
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
