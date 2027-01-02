class_name SmallMapView
extends Control

## **The small map**: the known land with no frame, in a box that never changes size, under a strip of
## `Map`, `−` and `+`. While an overlay is on, its name and ✕ stand above and its key takes `Map`'s place.

## The map was pressed or dragged at a hex of the world.
signal pan_requested(hex: Vector2i)
signal open_requested
signal zoom_requested(direction: int)
signal overlay_cleared

const WIDTH := 240.0
const ROW_HEIGHT := 44.0
## Where the strip starts, and where the map box starts under it: the strip lies half over the map.
const STRIP_TOP := 40.0
const MAP_TOP := 62.0
const MAP_SIZE := Vector2(WIDTH, 180.0)
## A world with a few known hexes is not blown up past this.
const MAX_HEX_RADIUS := 14.0
const GLYPH_SIZE := 32
## `−` and `+`, and the gap that keeps them off the key.
const ZOOM_WIDTH := 38.0
const ZOOM_GAP := 8.0
const FADE_ALPHA := 0.8

var _model: MapModel = null
var _name_row: HBoxContainer = null
var _name_link: Button = null
var _map_link: Button = null
var _key_holder: HBoxContainer = null
## The name row's key to the dark tone of deadly ground.
var _deadly: HBoxContainer = null
var _zoom_out: Button = null
var _zoom_in: Button = null
var _canvas: Control = null
var _marks: Control = null
## The part of the grid on screen, in columns and rows from the cut.
var _frames: Array[Rect2] = []
var _selected := Vector2i(-1, -1)
var _dragging := false


func setup(model: MapModel) -> void:
	_model = model
	name = "SmallMap"
	theme = LookStyle.theme()
	custom_minimum_size = Vector2(WIDTH, MAP_TOP + MAP_SIZE.y)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas = _layer("SmallMapLand", _draw_land)
	_canvas.mouse_filter = Control.MOUSE_FILTER_STOP
	_canvas.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_canvas.gui_input.connect(_on_map_input)
	_marks = _layer("SmallMapMarks", _draw_marks)
	add_child(_strip_fade())
	_name_row = _row(0.0)
	_name_link = LookStyle.link("", func() -> void: open_requested.emit())
	_name_link.tooltip_text = HudMapViewVocab.OPEN_TIP
	_name_row.add_child(_name_link)
	_name_row.add_child(_spacer())
	_deadly = HBoxContainer.new()
	_deadly.name = "DeadlyKey"
	_deadly.add_theme_constant_override("separation", OverlayKey.GAP)
	_name_row.add_child(_deadly)
	var close := LookStyle.close_button(func() -> void: overlay_cleared.emit())
	close.name = "ClearOverlay"
	close.tooltip_text = HudMapViewVocab.CLEAR_TIP
	close.custom_minimum_size = Vector2(ROW_HEIGHT, ROW_HEIGHT)
	_name_row.add_child(close)
	_name_row.visible = false
	var strip := _row(STRIP_TOP)
	_map_link = LookStyle.link(HudMapViewVocab.MAP_WORD, func() -> void: open_requested.emit())
	_map_link.name = "OpenMap"
	_map_link.tooltip_text = HudMapViewVocab.MAP_TIP
	strip.add_child(_map_link)
	_key_holder = HBoxContainer.new()
	strip.add_child(_key_holder)
	strip.add_child(_spacer())
	var gap := Control.new()
	gap.custom_minimum_size.x = ZOOM_GAP
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	strip.add_child(gap)
	_zoom_out = _zoom_button(LookStyle.LOWER_GLYPH, -1)
	_zoom_out.name = "ZoomOut"
	strip.add_child(_zoom_out)
	_zoom_in = _zoom_button(LookStyle.RAISE_GLYPH, 1)
	_zoom_in.name = "ZoomIn"
	strip.add_child(_zoom_in)
	for button: Button in [_name_link, close, _map_link, _zoom_out, _zoom_in]:
		button.focus_mode = Control.FOCUS_NONE


func _layer(layer_name: String, draws: Callable) -> Control:
	var layer := Control.new()
	layer.name = layer_name
	layer.position = Vector2(0.0, MAP_TOP)
	layer.size = MAP_SIZE
	layer.clip_contents = true
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.draw.connect(draws)
	add_child(layer)
	return layer


func _row(top: float) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 0)
	row.position = Vector2(0.0, top)
	row.size = Vector2(WIDTH, ROW_HEIGHT)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(row)
	return row


func _spacer() -> Control:
	var space := Control.new()
	space.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	space.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return space


## A soft brown behind the strip, so its words read over the map.
func _strip_fade() -> TextureRect:
	var gradient := Gradient.new()
	gradient.colors = PackedColorArray([Color(LookStyle.BROWN, 0.0),
		Color(LookStyle.BROWN, FADE_ALPHA), Color(LookStyle.BROWN, 0.0)])
	gradient.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.fill_to = Vector2(0.0, 1.0)
	var fade := TextureRect.new()
	fade.texture = texture
	fade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	fade.position = Vector2(0.0, STRIP_TOP)
	fade.size = Vector2(WIDTH, ROW_HEIGHT)
	fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return fade


func _zoom_button(glyph: String, direction: int) -> Button:
	var button := LookStyle.link(glyph, func() -> void: zoom_requested.emit(direction), GLYPH_SIZE)
	(button as LookStyle.LookLink).plain = true
	button.custom_minimum_size = Vector2(ZOOM_WIDTH, ROW_HEIGHT)
	return button


## The overlay's name and key, or `Map` again. `legend` is empty with no overlay painted.
func show_overlay(label: String, legend: Dictionary) -> void:
	var on := label != ""
	_name_row.visible = on
	_name_link.text = label
	_map_link.visible = not on
	for child in _key_holder.get_children():
		_key_holder.remove_child(child)
		child.queue_free()
	_key_holder.visible = on
	for child in _deadly.get_children():
		_deadly.remove_child(child)
		child.queue_free()
	if not on:
		return
	for row: Dictionary in legend.get("keys", []):
		if row.has("small_color"):
			_deadly.add_child(OverlayKey.swatch({"color": row["small_color"]}))
			_deadly.add_child(LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET, String(row["label"])))
	if legend.has("ramp"):
		_key_holder.add_child(OverlayKey.ramp_row(legend, OverlayKey.SMALL_STEP_SIZE))
		return
	var swatches := HBoxContainer.new()
	swatches.add_theme_constant_override("separation", OverlayKey.GAP)
	for row: Dictionary in legend.get("rows", []).slice(0, OverlaySteps.STEPS):
		var swatch := OverlayKey.swatch(row)
		swatch.tooltip_text = "%s %s" % [String(row.get("label", "")), String(row.get("value_text", ""))]
		swatches.add_child(swatch)
	_key_holder.add_child(swatches)


## While a command is being aimed the map view is not offered.
func set_aiming(aiming: bool) -> void:
	for link: Button in [_map_link, _name_link]:
		LookStyle.set_link_enabled(link, not aiming, HudMapViewVocab.AIMING_REASON)
	if not aiming:
		_map_link.tooltip_text = HudMapViewVocab.MAP_TIP
		_name_link.tooltip_text = HudMapViewVocab.OPEN_TIP


func set_zoom(factor: float) -> void:
	_zoom_in.tooltip_text = HudMapViewVocab.ZOOM_IN_TIP % factor
	_zoom_out.tooltip_text = HudMapViewVocab.ZOOM_OUT_TIP % factor


func refresh_land() -> void:
	_canvas.queue_redraw()
	refresh_marks()


func refresh_marks() -> void:
	_marks.queue_redraw()


## The view frame and the ring; redrawn only when either moved.
func show_view(columns: Rect2, selected: Vector2i) -> void:
	var frames := frame_pieces(columns)
	if frames == _frames and selected == _selected:
		return
	_frames = frames
	_selected = selected
	_marks.queue_redraw()


## Hex radius and top left of the known land inside the box.
func fit() -> Dictionary:
	var unit := _model.known.unit_size()
	if unit.x <= 0.0 or unit.y <= 0.0:
		return {"radius": 0.0, "origin": Vector2.ZERO}
	var radius := minf(MAX_HEX_RADIUS, minf(MAP_SIZE.x / unit.x, MAP_SIZE.y / unit.y))
	return {"radius": radius, "origin": (MAP_SIZE - unit * radius) * 0.5}


## `columns` is the view in grid columns and rows (column 0 at the grid's own left). Cut as the land
## is: one rect, or two where the view truly shows both ends of it. Rects are in the box's px.
func frame_pieces(columns: Rect2) -> Array[Rect2]:
	var pieces: Array[Rect2] = []
	var known := _model.known
	var shape := fit()
	var radius: float = shape["radius"]
	if radius <= 0.0 or not columns.has_area():
		return pieces
	var spans: Array[Vector2] = []
	var start := columns.position.x - float(known.cut)
	var wraps: bool = _model._view._wrap_horizontal
	if wraps and columns.size.x >= float(known.width):
		spans.append(Vector2(0.0, float(known.span)))
	elif wraps:
		start = fposmod(start, float(known.width))
		for shift: float in [0.0, -float(known.width)]:
			spans.append(Vector2(start + shift, start + shift + columns.size.x))
	else:
		spans.append(Vector2(start, start + columns.size.x))
	var column := MapView.SQRT3 * radius
	var row := 1.5 * radius
	var top := (columns.position.y - float(known.row_min)) * row + radius
	var origin: Vector2 = shape["origin"]
	var land := Rect2(origin, known.unit_size() * radius)
	for span in spans:
		var left := maxf(span.x, 0.0)
		var right := minf(span.y, float(known.span))
		if right <= left:
			continue
		var piece := Rect2(origin + Vector2(left * column + column * 0.5, top),
			Vector2((right - left) * column, columns.size.y * row)).intersection(land)
		if piece.has_area():
			pieces.append(piece)
	return pieces


func frames() -> Array[Rect2]:
	return _frames


## The box the known land is drawn into, in canvas px.
func map_rect() -> Rect2:
	return _canvas.get_global_rect()


## The centre of a known hex in the box, for a press.
func hex_point(hex: Vector2i) -> Vector2:
	var shape := fit()
	return shape["origin"] + _model.known.unit_center(hex.x, hex.y) * float(shape["radius"])


func hex_at(point: Vector2) -> Vector2i:
	var shape := fit()
	var radius: float = shape["radius"]
	if radius <= 0.0:
		return Vector2i(-1, -1)
	return _model.known.hex_at((point - shape["origin"]) / radius)


## Every button and the wheel stop here: nothing pressed on the small map reaches the map under it.
func _on_map_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_dragging = event.pressed
			if event.pressed:
				_press(event.position)
		_canvas.accept_event()
	elif event is InputEventMouseMotion and _dragging:
		_press(event.position)
		_canvas.accept_event()


func _press(point: Vector2) -> void:
	var hex := hex_at(point)
	if hex.x >= 0:
		pan_requested.emit(hex)


func _draw_land() -> void:
	var mesh := _model.mesh()
	var shape := fit()
	var radius: float = shape["radius"]
	if mesh == null or radius <= 0.0:
		return
	_canvas.draw_mesh(mesh, null, Transform2D(0.0, Vector2(radius, radius), 0.0, shape["origin"]))


func _draw_marks() -> void:
	var known := _model.known
	var shape := fit()
	var radius: float = shape["radius"]
	if radius <= 0.0:
		return
	var origin: Vector2 = shape["origin"]
	for frame in _frames:
		MapMarkShapes.view_frame(_marks, frame)
	for mark: Dictionary in _model.marks:
		var hex: Vector2i = mark["hex"]
		if known.holds(hex.x, hex.y):
			MapMarkShapes.small(_marks, origin + known.unit_center(hex.x, hex.y) * radius, mark["kind"])
	if known.holds(_selected.x, _selected.y):
		MapMarkShapes.ring(_marks, origin + known.unit_center(_selected.x, _selected.y) * radius)
