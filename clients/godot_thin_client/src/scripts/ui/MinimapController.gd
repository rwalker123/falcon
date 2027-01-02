class_name MinimapController
extends RefCounted

## **MapView's two small pictures of the world**: the small map in the corner and the map view's panel,
## with the overlay choice both show. `MapView` holds one and calls it; the model behind them is
## `MapModel`, the views `SmallMapView` and `MapViewPanel`.
##
## MapView still owns `_explored_bounds_world` (a pan-clamp concern); this writes it from the known
## land.

## The floating layer used without a HUD (the map harnesses).
const FLOATING_LAYER := 102
const FLOATING_MARGIN := 16.0
## Between the map view and what stands beside it.
const VIEW_MARGIN := 24.0
## The map view's panel without a HUD to place it.
const FLOATING_PANEL := Rect2(28.0, 24.0, 444.0, 0.0)

var small: SmallMapView = null
var panel: MapViewPanel = null
var choice: OverlayChoice = null

var _view: MapView = null
var _model: MapModel = null
## What the land and the painted colours were last read from, and what each surface last drew.
var _land_stamp: Array = []
var _paint_stamp: Array = []
var _shown_small: Array = []
var _shown_panel: Array = []
var _marks_queued := false


func _init(view: MapView) -> void:
	_view = view
	_model = MapModel.new(view)


func model() -> MapModel:
	return _model


## A new world: nothing read of the old one still stands.
func forget() -> void:
	_land_stamp = []
	_paint_stamp = []


## The view moved or the selection changed.
func queue_indicator_redraw() -> void:
	sync_view()


func _setup() -> void:
	small = SmallMapView.new()
	small.setup(_model)
	panel = MapViewPanel.new()
	panel.visible = false
	var hud := _view._hud_layer
	if hud != null and hud.has_method("get_minimap_container"):
		hud.get_minimap_container().add_child(small)
		hud.add_child(panel)
		var layout: ScreenLayoutController = hud.screen_layout()
		layout.layout_changed.connect(_place_panel)
		layout.map_view_close_wanted.connect(_view.close_map_view)
		layout.map_wanted.connect(_view.open_map_view)
		layout.map_overlay_cleared.connect(_clear_overlay)
		_view.aiming_changed.connect(layout.set_aiming)
	else:
		var layer := CanvasLayer.new()
		layer.layer = FLOATING_LAYER
		_view.add_child(layer)
		layer.add_child(small)
		layer.add_child(panel)
		_place_floating()
		_view.get_viewport().size_changed.connect(_place_floating)
	choice = OverlayChoice.new(_view)
	choice.changed.connect(_show_choice)
	_view.aiming_changed.connect(small.set_aiming)
	small.pan_requested.connect(_on_pan_requested)
	small.open_requested.connect(_view.open_map_view)
	small.zoom_requested.connect(_view.zoom_step)
	small.overlay_cleared.connect(_clear_overlay)
	panel.close_asked.connect(_view.close_map_view)
	panel.overlay_picked.connect(func(key: String) -> void: choice.pick(key))
	_view.map_view_toggled.connect(_on_view_toggled)
	_view.zoom_changed.connect(small.set_zoom)
	_view.tree_exiting.connect(_release, CONNECT_ONE_SHOT)
	_view.map_camera().area = _view_area
	ClientSettings.changed.connect(_on_settings_changed)
	small.set_zoom(_view.zoom_factor)


func update() -> void:
	if _view.grid_width == 0 or _view.grid_height == 0:
		return
	# Set up on the first call, once `Main` has had its chance to give the map the HUD.
	if small == null:
		_setup()
	read()
	# Deferred: the bands' troubles are read once the HUD has the same snapshot.
	if not _marks_queued:
		_marks_queued = true
		_refresh_marks.call_deferred()


## Read again only what changed: the land and the fog, then the painted colours. Each is told by its
## own contents, so a snapshot that moved neither costs the hashing of them.
func read() -> void:
	if small == null:
		return
	var fow := _view.is_fow_enabled()
	var land := [Vector2i(_view.grid_width, _view.grid_height), _view._wrap_horizontal, fow,
		hash(_view._visibility_array()) if fow else 0]
	if land != _land_stamp:
		_land_stamp = land
		_read_land()
	var paint := [land, hash(_view.terrain_overlay), _view.active_overlay_key, _painted_hash()]
	if paint != _paint_stamp:
		_paint_stamp = paint
		_model.drop_mesh()
		small.refresh_land()
		if _view.map_view_open():
			_view.queue_redraw()


func _read_land() -> void:
	_model.rebuild_land()
	var known := _model.known
	if _view.is_fow_enabled() and not known.is_empty():
		_view._explored_bounds_world = _view._compute_explored_bounds_world(
			Rect2i(known.cut, known.row_min, known.span, known.rows()), 1.0)
	else:
		_view._explored_bounds_world = Rect2()
	# The open view fits what is known now, so that a hex is pressed where it is drawn.
	_view.map_camera().take_land(known)
	if _view.map_view_open():
		_view.settle_layout()


## What the painted channel's colours are worked out from.
func _painted_hash() -> int:
	var key := _view.active_overlay_key
	if _view.terrain_art_showing():
		return 0
	if key == MapView.TERRAIN_TAGS_OVERLAY_KEY:
		return hash(_view.terrain_tags_overlay)
	var steps := _view.overlay_steps()
	return hash([_view._overlay_array(key), _view._overlay_raw_array(key), steps.breaks, steps.slots,
		_view.highlighted_culture_layer_ids])


func _refresh_marks() -> void:
	_marks_queued = false
	if small == null:
		return
	var hud := _view._hud_layer
	var endangered: Array = hud.endangered_wards() if hud != null and hud.has_method("endangered_wards") else []
	var before := _model.marks.duplicate()
	_model.rebuild_marks(endangered)
	sync_view()
	if _model.marks != before:
		small.refresh_marks()
		if _view.map_view_open():
			_view.queue_redraw()


## The view frame and the selection ring.
func sync_view() -> void:
	if small == null or _view.last_hex_radius <= 0.0:
		return
	var columns := Rect2(_view._last_visible_col_start, _view._last_visible_row_start,
		_view._last_visible_col_end - _view._last_visible_col_start,
		_view._last_visible_row_end - _view._last_visible_row_start)
	small.show_view(columns, _model.selected_hex())


## The overlay changed or was rebuilt: its colours on the small map, its name and key, the panel.
func _show_choice() -> void:
	read()
	var key := choice.selected_key
	var label := ""
	var legend: Dictionary = {}
	if key != OverlayChannels.NO_OVERLAY_KEY:
		label = OverlayChannels.short_label(_view, key)
		legend = _legend()
	if [label, legend] != _shown_small:
		_shown_small = [label, legend]
		small.show_overlay(label, legend)
		var hud := _view._hud_layer
		if hud != null and hud.has_method("screen_layout"):
			hud.screen_layout().set_map_overlay(label)
	_refresh_panel()


## The legend the map last published, which saves working it out again.
func _legend() -> Dictionary:
	return choice.legend if not choice.legend.is_empty() else _view.current_overlay_legend()


func _clear_overlay() -> void:
	choice.pick(OverlayChannels.NO_OVERLAY_KEY)


## Rebuilds the panel when what it shows changed, or always with `force` (its room or a switch moved).
func _refresh_panel(force: bool = false) -> void:
	if not _view.map_view_open():
		return
	var key := choice.selected_key
	var legend := _legend().duplicate()
	var descriptor := OverlayChannels.descriptor_for(_view, key)
	if StringName(descriptor.get("legend_kind", OverlayLegend.KIND_RAMP)) == OverlayLegend.KIND_FACTS:
		var facts: Array = []
		for line in OverlayChannels.facts_for(_view, descriptor):
			facts.append({"text": line})
		legend = {"key": key, "description": descriptor.get("description", ""), "facts": facts,
			"rows": [{"color": _view.overlay_color_for(key), "label": String(descriptor.get("label", ""))}]}
	var rows := OverlayChannels.map_rows(_view)
	if not force and [rows, key, legend] == _shown_panel:
		return
	_shown_panel = [rows, key, legend]
	panel.show_rows(rows, key, legend)


func _on_view_toggled(open: bool) -> void:
	panel.visible = open
	small.visible = not open
	var hud := _view._hud_layer
	if open:
		panel.open_at_choice()
	if hud != null and hud.has_method("screen_layout"):
		hud.screen_layout().set_map_view_open(open)
	if open:
		_place_panel()
		_refresh_panel(true)


func _on_settings_changed() -> void:
	if _view.map_view_open():
		panel.rebuild.call_deferred()


## The map goes: what stands in the HUD goes with it, and nothing of the HUD reaches it any more.
func _release() -> void:
	var hud := _view._hud_layer
	if is_instance_valid(hud) and hud.has_method("screen_layout"):
		var layout: ScreenLayoutController = hud.screen_layout()
		if layout != null and layout.layout_changed.is_connected(_place_panel):
			layout.layout_changed.disconnect(_place_panel)
			layout.map_overlay_cleared.disconnect(_clear_overlay)
	if ClientSettings.changed.is_connected(_on_settings_changed):
		ClientSettings.changed.disconnect(_on_settings_changed)
	for surface: Control in [small, panel]:
		if is_instance_valid(surface):
			surface.queue_free()


func _place_panel() -> void:
	var hud := _view._hud_layer
	if hud == null or not panel.visible:
		return
	var layout: ScreenLayoutController = hud.screen_layout()
	var room := layout.rect(ScreenLayout.LIST_TEXT)
	var resized := panel.size != room.size
	panel.position = room.position
	panel.size = room.size
	if resized:
		_refresh_panel(true)
	_view.queue_redraw()


func _place_floating() -> void:
	var canvas := _view.get_viewport().get_visible_rect().size
	small.size = small.custom_minimum_size
	small.position = canvas - small.size - Vector2(FLOATING_MARGIN, FLOATING_MARGIN)
	panel.position = FLOATING_PANEL.position
	panel.size = Vector2(FLOATING_PANEL.size.x, canvas.y - FLOATING_PANEL.position.y * 2.0)


## Where the map view fits the land, in canvas units: right of the panel's place, and clear of the
## turn orb where the two would meet.
func _view_area() -> Rect2:
	var hud := _view._hud_layer
	if hud == null:
		var canvas := _view.get_viewport().get_visible_rect().size
		var left := FLOATING_PANEL.end.x + VIEW_MARGIN
		return Rect2(left, VIEW_MARGIN, canvas.x - left - VIEW_MARGIN, canvas.y - VIEW_MARGIN * 2.0)
	var layout: ScreenLayoutController = hud.screen_layout()
	var room := layout.rect(ScreenLayout.ROOM)
	var left := layout.rect(ScreenLayout.LIST_SOLID).end.x + VIEW_MARGIN
	var area := Rect2(left, room.position.y + VIEW_MARGIN,
		room.end.x - VIEW_MARGIN - left, room.size.y - VIEW_MARGIN * 2.0)
	var orb := layout.rect(ScreenLayout.CORNER)
	var unit := _model.known.unit_size()
	if orb.has_area() and unit.x > 0.0:
		var scale := minf(area.size.x / unit.x, area.size.y / unit.y)
		var land := Rect2(area.get_center() - unit * scale * 0.5, unit * scale)
		if land.intersects(orb):
			# Whichever cut leaves the bigger hexes.
			var beside := minf((orb.position.x - left) / unit.x, area.size.y / unit.y)
			var above := minf(area.size.x / unit.x, (orb.position.y - area.position.y) / unit.y)
			if beside >= above:
				area.size.x = orb.position.x - area.position.x
			else:
				area.size.y = orb.position.y - area.position.y
	return area


func _on_pan_requested(hex: Vector2i) -> void:
	if _view.last_hex_radius <= 0.0:
		return
	_view.focus_on_tile(hex.x, hex.y)
	_view._map_moved = true
