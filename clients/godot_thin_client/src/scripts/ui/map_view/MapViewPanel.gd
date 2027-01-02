class_name MapViewPanel
extends Control

## **The map view's own panel**, standing where the list stands: `Map` and ✕, the overlays as rows with
## a small picture, the chosen one on the light wash with its key under it, then the map's layer
## switches. Pages, never a scroll bar.

signal close_asked
signal overlay_picked(key: String)

const THUMB_PATH := "res://assets/map_view/thumb_%s.png"
const LAND_THUMB := "land"
const THUMB_SIZE := Vector2(120, 62)
const ROW_GAP := 3.0
const ROW_NAME_SIZE := 24
const HEADING_PX := 46
const HEADER_HEIGHT := 72.0
const PAGER_HEIGHT := 44.0
const SECTION_GAP := 10.0
## Kept clear under the rows for the chosen one's key, so the pages do not move with the choice.
const KEY_RESERVE := 150.0
const KEY_INDENT := 140
const SWITCH_HEIGHT := 36.0
## Narrower than this the switches stand in one column.
const TWO_COLUMNS_FROM := 420.0
const DOT_RADIUS := 6.0

var _column: VBoxContainer = null
var _rows: Array[Dictionary] = []
var _chosen := OverlayChannels.NO_OVERLAY_KEY
var _legend: Dictionary = {}
var _page := 0
var _follow_choice := true


func _init() -> void:
	name = "MapViewPanel"
	theme = LookStyle.theme()
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true


func show_rows(rows: Array[Dictionary], chosen: String, legend: Dictionary) -> void:
	_follow_choice = _follow_choice or chosen != _chosen
	_rows = rows
	_chosen = chosen
	_legend = legend
	rebuild()


## Open on the page the chosen row is on.
func open_at_choice() -> void:
	_follow_choice = true


func rebuild() -> void:
	if _column != null:
		remove_child(_column)
		_column.queue_free()
	_column = VBoxContainer.new()
	_column.add_theme_constant_override("separation", int(ROW_GAP))
	_column.size = size
	add_child(_column)
	_column.add_child(_header())
	var per_page := rows_per_page()
	var pages := maxi(1, ceili(float(_rows.size()) / per_page))
	if _follow_choice:
		for index in _rows.size():
			if String(_rows[index]["key"]) == _chosen:
				_page = index / per_page
		_follow_choice = false
	_page = clampi(_page, 0, pages - 1)
	for row: Dictionary in _rows.slice(_page * per_page, (_page + 1) * per_page):
		_column.add_child(_row(row))
		if String(row["key"]) == _chosen:
			_column.add_child(_key())
	if pages > 1:
		var pager := LookStyle.pick(LookStyle.NOTE_SIZE)
		pager.name = "RowPages"
		pager.set_pick(HudLandPanelVocab.PAGE_OF % [_page + 1, pages], true, false)
		pager.stepped.connect(func(by: int) -> void:
			_page = posmod(_page + by, pages)
			rebuild())
		_column.add_child(pager)
	var gap := Control.new()
	gap.custom_minimum_size.y = SECTION_GAP
	_column.add_child(gap)
	_column.add_child(_switches())


func rows_per_page() -> int:
	var room := size.y - HEADER_HEIGHT - _switches_height() - KEY_RESERVE - PAGER_HEIGHT - SECTION_GAP
	return maxi(1, int(room / (THUMB_SIZE.y + ROW_GAP)))


func _switch_columns() -> int:
	return 2 if size.x >= TWO_COLUMNS_FROM else 1


func _switches_height() -> float:
	return ceilf(float(MapToggles.ROWS.size()) / _switch_columns()) * SWITCH_HEIGHT


func _header() -> HBoxContainer:
	var header := HBoxContainer.new()
	header.custom_minimum_size.y = HEADER_HEIGHT
	var title := LookStyle.heading(HudMapViewVocab.MAP_WORD)
	title.add_theme_font_size_override("font_size", HEADING_PX)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	var close := LookStyle.close_button(func() -> void: close_asked.emit())
	close.name = "CloseMap"
	close.tooltip_text = HudMapViewVocab.CLOSE_TIP
	close.focus_mode = Control.FOCUS_NONE
	close.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(close)
	return header


func _row(row: Dictionary) -> Button:
	var key := String(row["key"])
	var chosen := key == _chosen
	var button := Button.new()
	button.name = "Row_%s" % (key if key != "" else LAND_THUMB)
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.custom_minimum_size.y = THUMB_SIZE.y
	button.tooltip_text = String(row.get("description", ""))
	var wash := StyleBoxFlat.new()
	wash.bg_color = LookStyle.SELECTED_WASH
	var plain: StyleBox = wash if chosen else StyleBoxEmpty.new()
	for state in ["normal", "hover", "pressed", "hover_pressed"]:
		button.add_theme_stylebox_override(state, wash if state.begins_with("hover") else plain)
	button.pressed.connect(func() -> void: overlay_picked.emit(key))
	var line := HBoxContainer.new()
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.set_anchors_preset(Control.PRESET_FULL_RECT)
	line.add_theme_constant_override("separation", int(KEY_INDENT - THUMB_SIZE.x))
	button.add_child(line)
	var thumb := TextureRect.new()
	thumb.custom_minimum_size = THUMB_SIZE
	thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var path := THUMB_PATH % (key if key != "" else LAND_THUMB)
	if ResourceLoader.exists(path):
		thumb.texture = load(path)
	line.add_child(thumb)
	var words := LookStyle.text(ROW_NAME_SIZE, LookStyle.Tone.INK, String(row["label"]))
	if chosen:
		words.add_theme_font_override("font", LookStyle.strong_font())
	words.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	words.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_child(words)
	return button


func _key() -> Control:
	var back := PanelContainer.new()
	back.name = "ChosenKey"
	var wash := StyleBoxFlat.new()
	wash.bg_color = LookStyle.SELECTED_WASH
	wash.content_margin_left = LookStyle.FOCUS_OUTSET
	wash.content_margin_right = LookStyle.FOCUS_OUTSET
	wash.content_margin_bottom = LookStyle.FOCUS_OUTSET
	back.add_theme_stylebox_override("panel", wash)
	var key := OverlayKey.new()
	key.room = size.x - LookStyle.FOCUS_OUTSET * 2.0
	back.add_child(key)
	key.show_legend(_legend)
	return back


func _switches() -> GridContainer:
	var grid := GridContainer.new()
	grid.name = "Switches"
	grid.columns = _switch_columns()
	grid.add_theme_constant_override("h_separation", 0)
	grid.add_theme_constant_override("v_separation", 0)
	for row: Dictionary in MapToggles.ROWS:
		grid.add_child(_switch(row))
	return grid


func _switch(row: Dictionary) -> HBoxContainer:
	var key := String(row[MapToggles.KEY])
	var line := HBoxContainer.new()
	line.custom_minimum_size.y = SWITCH_HEIGHT
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var dot := Dot.new()
	dot.on = ClientSettings.is_map_toggle_on(key)
	dot.custom_minimum_size = Vector2(DOT_RADIUS, DOT_RADIUS) * 3.0
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(dot)
	var word := LookStyle.link(String(row[MapToggles.LABEL]), func() -> void:
		ClientSettings.set_map_toggle(key, not ClientSettings.is_map_toggle_on(key))
		rebuild.call_deferred())
	word.name = "Switch_%s" % key
	word.focus_mode = Control.FOCUS_NONE
	word.tooltip_text = String(row[MapToggles.TOOLTIP])
	word.custom_minimum_size.y = SWITCH_HEIGHT
	line.add_child(word)
	return line


class Dot:
	extends Control

	const SEGMENTS := 24
	const RING := 1.5

	var on := false

	func _draw() -> void:
		var at := size * 0.5
		if on:
			draw_circle(at, MapViewPanel.DOT_RADIUS, LookStyle.GOLD)
		else:
			draw_arc(at, MapViewPanel.DOT_RADIUS, 0.0, TAU, SEGMENTS, LookStyle.OFF, RING, true)
