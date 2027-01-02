extends RefCounted
## THE SMALL MAP AND THE MAP VIEW on the HUD (issue #1239): the corner stays put as land is found, and
## the view takes the screen but for the turn orb and gives it back.

const EXPECTED_CHECKPOINTS := 24

const InspectorScene := preload("res://src/ui/InspectorLayer.tscn")
const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")
const STOPPED_BUTTONS: Array[MouseButton] = [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_WHEEL_DOWN]

const GRID := Vector2i(56, 36)
const HOME := Vector2i(28, 18)
## Hexes known in each direction from home: a first camp, then a wide one.
const FIRST_REACH := Vector2i(1, 0)
const WIDE_REACH := Vector2i(20, 9)
const CANVASES: Array[Vector2i] = [Vector2i(1280, 800), Vector2i(1920, 1080), Vector2i(3840, 1050)]
const SMALL_SCALE := 1.5
const SMALLEST_TEXT := 18
const LAND_IDS: Array[int] = [0, 1, 4, 6, 7]
const PIXEL := 1.0

var h
var _view: Node2D = null


func run(harness) -> void:
	h = harness
	var layout: ScreenLayoutController = h._hud.screen_layout()
	h._hud.stage().reset()
	h._hud.release_selection()
	h._canvas_size = CANVASES[1]
	await h._settle()
	_view = h.MAP_VIEW_SCRIPT.new()
	h.add_child(_view)
	_view.set_hud_reference(h._hud)
	var forward := func() -> void: h.MAIN_SCRIPT.forward_screen_layout(layout, _view, null)
	layout.layout_changed.connect(forward)
	_view.set_fow_enabled(true)
	_show(FIRST_REACH)
	forward.call()
	await h._settle()
	await h._settle()

	for canvas: Vector2i in CANVASES:
		h._canvas_size = canvas
		_show(FIRST_REACH)
		await h._settle()
		await h._settle()
		var first: Rect2 = h._hud.nav_backing.get_global_rect()
		var tag := "%dx%d" % [canvas.x, canvas.y]
		await h._save("small_map_first_%s" % tag)
		_show(WIDE_REACH)
		_view.overlay_choice().pick("terrain_tags")
		await h._settle()
		await h._settle()
		var wide: Rect2 = h._hud.nav_backing.get_global_rect()
		h._assert_hud("%s: the corner stands still as land is found and an overlay comes on (%s, %s)"
				% [tag, first, wide], first.is_equal_approx(wide) and first.has_area())
		_view.overlay_choice().pick(OverlayChannels.NO_OVERLAY_KEY)
		await h._settle()
		await h._save("small_map_wide_%s" % tag)

		var small: SmallMapView = _view._minimap.small
		var taken: Array[String] = []
		for part: String in ["ZoomOut", "ZoomIn", "SmallMapMarks", "OpenMap"]:
			var control := small.find_child(part, true, false) as Control
			for button: MouseButton in STOPPED_BUTTONS:
				if await _reaches_map(control.get_global_rect().get_center(), button):
					taken.append("%s %d" % [part, button])
			_view.close_map_view()
			await h._settle()
		h._assert_hud("%s: no button or wheel on the small map reaches the map (%s)" % [tag, taken], taken.is_empty())
		_view.close_map_view()
		await h._settle()
		var panel: MapViewPanel = _view._minimap.panel
		(small.find_child("OpenMap", true, false) as Button).pressed.emit()
		await h._settle()
		await h._settle()
		h._assert_hud("%s: `Map` opens the view, and only the orb keeps the corner" % tag,
			_view.map_view_open() and panel.is_visible_in_tree() and not small.is_visible_in_tree()
				and h._hud.turn_orb.is_visible_in_tree() and not layout.panel_allowed())
		var window: Rect2 = h.get_viewport().get_visible_rect()
		var land: Rect2 = _view.local_rect_to_canvas(_view.map_camera().land_rect())
		h._assert_hud("%s: the known land stands right of the view's panel (%s beside %s)"
				% [tag, land, panel.get_global_rect()],
			window.grow(PIXEL).encloses(land) and land.position.x >= panel.get_global_rect().end.x - PIXEL)
		var wrong := _bad_controls(panel)
		h._assert_hud("%s: nothing in the panel is under %d px, scrolls or leaves the window (%s)"
				% [tag, SMALLEST_TEXT, wrong], wrong.is_empty())
		await h._save("small_map_view_%s" % tag)
		(panel.find_child("CloseMap", true, false) as Button).pressed.emit()
		await h._settle()
		await h._settle()
		h._assert_hud("%s: closing it gives the corner back where it was (%s)" % [tag, h._hud.nav_backing.get_global_rect()],
			not _view.map_view_open() and h._hud.nav_backing.get_global_rect().is_equal_approx(first))

	# The small layout keeps the word.
	h._canvas_size = CANVASES[0]
	await _scale(SMALL_SCALE)
	layout.set_panel_open(true)
	await h._settle()
	var link := h._hud.find_child("MapLink", true, false) as Button
	h._assert_hud("small layout: `Map` stands in the small map's place", link != null and link.is_visible_in_tree())
	link.pressed.emit()
	await h._settle()
	await h._settle()
	h._assert_hud("…and opens the map view", _view.map_view_open() and not link.is_visible_in_tree())
	await h._save("small_map_view_small_layout")
	_view.close_map_view()
	layout.set_panel_open(false)
	await _scale(ClientSettings.UI_SCALE_DEFAULT)

	await _gives_way()
	await _aiming()
	await _small_layout_overlay(layout)
	await _developer_picker()

	layout.layout_changed.disconnect(forward)
	_view.queue_free()
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._settle()


## A press and release moved out of any control's way shows up in the harness's unhandled input.
func _reaches_map(at: Vector2, button: MouseButton) -> bool:
	h._unhandled_press_seen = false
	for pressed: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = button
		event.pressed = pressed
		event.position = at
		event.global_position = at
		h.get_viewport().push_input(event, true)
	await h.get_tree().process_frame
	return h._unhandled_press_seen


## The map view, a work screen and a big view give way to each other, both directions.
func _gives_way() -> void:
	h._canvas_size = CANVASES[1]
	await h._settle()
	var stage: StageController = h._hud.stage()
	h._hud.open_knowledge_panel()
	await h._settle()
	await _open_view()
	h._assert_hud("the map view opened over a work screen parks it",
		_view.map_view_open() and not stage.root().is_visible_in_tree())
	_view.close_map_view()
	await h._settle()
	h._assert_hud("…and gives it back", h._hud.is_stage_open() and stage.root().is_visible_in_tree())
	await _open_view()
	h._hud.open_knowledge_panel()
	await h._settle()
	h._assert_hud("asking for the parked screen closes the map view",
		not _view.map_view_open() and stage.root().is_visible_in_tree())
	stage.reset()
	await h._settle()
	await _open_view()
	h._hud.open_knowledge_panel()
	await h._settle()
	h._assert_hud("…as opening a work screen over the map view does", not _view.map_view_open())
	stage.reset()
	await h._settle()

	h._job_patch(BaseFx.food_tile_fixture())
	await h._settle()
	await h._settle()
	var jobs: Variant = h._hud._jobs
	var shown: bool = jobs.view.is_visible_in_tree()
	await _open_view()
	h._assert_hud("the map view opened over a big view parks it (was up %s)" % shown,
		shown and _view.map_view_open() and not jobs.view.is_visible_in_tree())
	await h._save("small_map_view_over_big")
	_view.close_map_view()
	await h._settle()
	h._assert_hud("…and gives it back", jobs.view.is_visible_in_tree())
	await _open_view()
	jobs.open_big()
	await h._settle()
	h._assert_hud("opening a big view closes the map view", not _view.map_view_open())
	jobs.close()
	h._hud.release_selection()
	_view.close_map_view()
	await h._settle()


## While a command is being aimed the map view is not offered, and one that is up closes.
func _aiming() -> void:
	var aim := {"active": true, "need": "tile", "origin_x": HOME.x, "origin_y": HOME.y}
	await _open_view()
	_view.set_targeting(aim)
	await h._settle()
	h._assert_hud("a command being aimed closes the map view", not _view.map_view_open())
	await _open_view()
	var link := _view._minimap.small.find_child("OpenMap", true, false) as Button
	h._assert_hud("…and it is not offered while aiming (disabled %s)" % link.disabled,
		not _view.map_view_open() and link.disabled)
	_view.set_targeting({})
	await h._settle()
	h._assert_hud("…until the aim is over", not link.disabled)


## In the small layout the word `Map` reads as the overlay's name, with its ✕.
func _small_layout_overlay(layout: ScreenLayoutController) -> void:
	h._canvas_size = CANVASES[0]
	await _scale(SMALL_SCALE)
	layout.set_panel_open(true)
	await h._settle()
	_view.overlay_choice().pick("terrain_tags")
	await h._settle()
	await h._settle()
	var link := h._hud.find_child("MapLink", true, false) as Button
	var clear := h._hud.find_child("MapLinkClear", true, false) as Button
	var label := OverlayChannels.short_label(_view, "terrain_tags")
	h._assert_hud("small layout: the overlay's name and ✕ stand where `Map` does (%s)" % link.text,
		link.is_visible_in_tree() and link.text == label and clear != null and clear.is_visible_in_tree())
	await h._save("small_map_small_layout_overlay")
	if clear != null:
		clear.pressed.emit()
		await h._settle()
	h._assert_hud("…and ✕ takes the overlay off", link.text == ScreenLayoutController.MAP_WORD
		and _view.overlay_choice().selected_key == OverlayChannels.NO_OVERLAY_KEY)
	_view.overlay_choice().pick(OverlayChannels.NO_OVERLAY_KEY)
	layout.set_panel_open(false)
	await _scale(ClientSettings.UI_SCALE_DEFAULT)


func _open_view() -> void:
	_view.open_map_view()
	await h._settle()
	await h._settle()


func _developer_picker() -> void:
	var inspector: Node = InspectorScene.instantiate()
	h.add_child(inspector)
	var page: Node = inspector.get_node("RootPanel/TabContainer/Map")
	page.set_map_view(_view)
	var picker := page.find_child("DeveloperOverlayPicker", true, false) as OptionButton
	var offered: Array[String] = []
	for index in picker.item_count:
		offered.append(picker.get_item_text(index))
	var listed: Array[String] = []
	for row: Dictionary in OverlayChannels.map_rows(_view):
		listed.append(String(row["key"]))
	h._assert_hud("the developer overlays are the Inspector's and not the view's (%s; view %s)" % [offered, listed],
		picker.item_count > 1 and listed.all(func(key: String) -> bool: return not OverlayChannels.DEVELOPER_KEYS.has(key)))
	inspector.queue_free()


## The member is assigned, never `set_ui_scale`, which would write the settings file.
func _scale(value: float) -> void:
	ClientSettings.ui_scale = value
	ClientSettings.changed.emit()
	await h._settle()


func _bad_controls(root: Control) -> Array[String]:
	var out: Array[String] = []
	var window: Rect2 = h.get_viewport().get_visible_rect().grow(PIXEL)
	for node: Node in root.find_children("*", "Control", true, false):
		var control := node as Control
		if control.is_queued_for_deletion() or not control.is_visible_in_tree():
			continue
		if control is ScrollContainer:
			out.append("scroll %s" % control.name)
		var words := control is Label or control is Button
		if words and String(control.get("text")) != "" and control.get_theme_font_size("font_size") < SMALLEST_TEXT:
			out.append("%s at %d" % [control.get("text"), control.get_theme_font_size("font_size")])
		var box := control.get_global_rect()
		if words and not window.encloses(box):
			out.append("off screen %s" % control.name)
		if words and box.end.x > root.get_global_rect().end.x + PIXEL:
			out.append("past the panel %s" % control.get("text"))
	return out


func _show(reach: Vector2i) -> void:
	var total := GRID.x * GRID.y
	var vis := PackedFloat32Array()
	vis.resize(total)
	var terrain: Array = []
	terrain.resize(total)
	for i in total:
		var col := i % GRID.x
		var row := i / GRID.x
		vis[i] = 1.0 if absi(col - HOME.x) <= reach.x and absi(row - HOME.y) <= reach.y else 0.0
		terrain[i] = LAND_IDS[(col / 3 + row / 3) % LAND_IDS.size()]
	var channels := {"visibility": {"label": "Fog of War", "description": "", "normalized": vis, "raw": vis}}
	_view.display_snapshot({
		"grid": {"width": GRID.x, "height": GRID.y, "wrap_horizontal": true},
		"overlays": {"terrain": terrain, "channels": channels, "channel_order": PackedStringArray(channels.keys())},
		"populations": [], "herds": [],
	})
