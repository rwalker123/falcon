extends RefCounted

## THE LIST OVER THE MAP (#1236) — where it stands at each window size, what takes the mouse, how the map is
## centred, fitted and dragged beside it, what a big view does to it, and that every page name opens its page.
##
## One chapter of the `ui_preview` state walk, run in the order `ui_preview.gd`'s `CHAPTERS` lists it. It is
## LAST and takes the list down again, so no earlier frame moves.

## The checkpoints this chapter owes the walk — assertions made plus frames saved, as a FLOOR.
const EXPECTED_CHECKPOINTS := 30

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const MAP_VIEW_SCRIPT := preload("res://src/scripts/MapView.gd")

const FULL_CANVAS := Vector2i(1920, 1080)
const CANVASES: Array[Vector2i] = [Vector2i(1280, 800), FULL_CANVAS, Vector2i(3840, 1050)]
const INSPECTOR_ID := &"inspector"
const INSPECTOR_WIDTH := 380.0
const MAP_GRID := Vector2i(60, 40)
const MAP_ZOOM := 2.0
## How far inside the faded part and the solid part the clicks land.
const CLICK_INSET := 24.0
const DRAG_FAR := 100000.0
const PIXEL := 1.0

## The `ui_preview` harness node: the HUD under test, plus `_settle` / `_save` / `_assert_hud`.
var h


func run(harness) -> void:
	h = harness
	for child in h.get_children():
		if child is BandCityPanel:
			child.queue_free()
	await h.get_tree().process_frame
	var panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(panel)
	await h.get_tree().process_frame
	panel.set_active_tab(BandCityPanel.ZONE_BAND)
	h._hud.set_band_city_panel(panel)
	panel.cycle_requested.connect(h._hud.cycle_panel_band)  # as Main wires it
	var band := BandFx.band_fixture()
	h._hud.update_band_alerts([band])
	h._hud.show_unit_selection(band)
	await h._settle()
	await _where_it_stands(panel)
	await _words_fit(panel)
	h._canvas_size = FULL_CANVAS
	await h._settle()
	await _page_names(panel)
	await _arrows(panel)
	await _mouse(panel)
	await _big_view(panel)
	await _map(panel)
	h._hud.set_band_city_panel(null)
	panel.queue_free()
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._settle()


## Full height at the left of the open room, narrow under 1600 of it, and right of the Inspector.
func _where_it_stands(panel: BandCityPanel) -> void:
	for canvas: Vector2i in CANVASES:
		h._canvas_size = canvas
		await h._settle()
		for inspector: float in [0.0, INSPECTOR_WIDTH]:
			h._hud.set_reserved_inset(INSPECTOR_ID, SIDE_LEFT, inspector)
			await h._settle()
			await h._settle()
			var window: Vector2 = h.get_viewport().get_visible_rect().size
			var narrow := window.x - inspector < ScreenLayout.LIST_NARROW_BELOW
			var width := ScreenLayout.LIST_NARROW_SOLID_WIDTH if narrow else ScreenLayout.LIST_SOLID_WIDTH
			var want := Rect2(inspector, 0.0, width, window.y)
			var tag := "%dx%d%s" % [canvas.x, canvas.y, " beside the Inspector" if inspector > 0.0 else ""]
			h._assert_hud("%s: the list is %s (%s)" % [tag, want, panel.card_rect()],
				panel.card_rect().is_equal_approx(want))
			await h._save("list_%dx%d%s" % [canvas.x, canvas.y, "_inspector" if inspector > 0.0 else ""])
		h._hud.set_reserved_inset(INSPECTOR_ID, SIDE_LEFT, 0.0)
		await h._settle()


## At the window sizes the game is held to, with its own interface scale, no page is wider than the list:
## the sizes are walked wide to narrow, so a width kept from a wider list would show.
func _words_fit(panel: BandCityPanel) -> void:
	UiScaler.fit_in_harness = true
	UiScaler.apply()
	var sizes: Array[Vector2i] = CANVASES.duplicate()
	sizes.reverse()
	for size: Vector2i in sizes:
		h._canvas_size = size
		await h._settle()
		await h._settle()
		var wide: Array[String] = []
		for name_button in panel._names.get_children().map(func(c: Node) -> String: return String(c.name)):
			panel.set_active_tab(StringName(name_button.trim_prefix("Tab_").to_lower()))
			await h._settle()
			var needs := panel._frame.get_combined_minimum_size().x
			if needs > panel.card_rect().size.x + PIXEL:
				wide.append("%s %.0f" % [name_button, needs])
		h._assert_hud("%dx%d: no page is wider than the list (%.0f; %s)"
				% [size.x, size.y, panel.card_rect().size.x, wide], wide.is_empty())
	panel.set_active_tab(BandCityPanel.ZONE_BAND)
	UiScaler.fit_in_harness = false
	UiScaler.apply()
	await h._settle()


## The arrows beside the name are the walk: one band and no more is a walk of two, the band and the faction.
func _arrows(panel: BandCityPanel) -> void:
	panel._header._next.pressed.emit()
	await h._settle()
	h._assert_hud("the next arrow walks from the band to the faction page",
		h._hud._bandpanel._panel_is_faction)
	panel._header._prev.pressed.emit()
	await h._settle()
	h._assert_hud("and the other arrow walks back", not h._hud._bandpanel._panel_is_faction)


## Each word at the top of the list brings its page up.
func _page_names(panel: BandCityPanel) -> void:
	var opened: Array[String] = []
	var wrong: Array[String] = []
	var names: Array = panel._names.get_children()
	var count := names.size()
	for index in count:
		# Read before the press: a page turned to redraws the names.
		var word := panel._names.get_child(index) as Button
		var face := word.text
		var zone := StringName(String(word.name).trim_prefix("Tab_").to_lower())
		word.pressed.emit()
		await h._settle()
		# The Work page is drawn in its own host; every other page is the zone's own blocks.
		var page: Control = panel.work_page_host() if zone == BandCityPanel.ZONE_WORK \
			else panel.block_host(zone, null)
		if panel.shows_zone(zone) and page != null and page.is_visible_in_tree():
			opened.append(face)
		else:
			wrong.append(face)
	h._assert_hud("every page name opens its page (%s; not %s)" % [opened, wrong],
		wrong.is_empty() and opened.size() == count and count > 1)
	panel.set_active_tab(BandCityPanel.ZONE_BAND)
	await h._settle()


## The solid part takes the mouse; a click on the fade reaches the map.
func _mouse(panel: BandCityPanel) -> void:
	var solid := panel.card_rect()
	var layout: ScreenLayoutController = h._hud.screen_layout()
	var fade := layout.rect(ScreenLayout.LIST)
	var height := solid.size.y * 0.5
	h._assert_hud("the fade runs past the solid part (%s past %s)" % [fade, solid], fade.end.x > solid.end.x)
	h._assert_hud("a click on the fade reaches the map",
		await _reaches_map(Vector2(solid.end.x + CLICK_INSET, height)))
	h._assert_hud("…and one on the list does not",
		not await _reaches_map(Vector2(solid.end.x - CLICK_INSET, height)))


func _reaches_map(at: Vector2) -> bool:
	h._unhandled_press_seen = false
	for pressed: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		event.position = at
		event.global_position = at
		h.get_viewport().push_input(event, true)
	await h.get_tree().process_frame
	return h._unhandled_press_seen


func _big_view(panel: BandCityPanel) -> void:
	var layout: ScreenLayoutController = h._hud.screen_layout()
	var stood := panel.card_rect()
	layout.set_big_open(true)
	await h._settle()
	var big := layout.rect(ScreenLayout.BIG)
	h._assert_hud("a big view covers the list from the left edge (%s over %s)" % [big, stood],
		big.position.x <= stood.position.x and big.end.x >= stood.end.x)
	h._assert_hud("…and the list under it is put away, taking no input", not panel.card_rect().has_area()
		and not panel._root.is_visible_in_tree())
	layout.set_big_open(false)
	await h._settle()
	h._assert_hud("closing it gives the list back (%s)" % panel.card_rect(), panel.card_rect().is_equal_approx(stood))


## The map runs under the list: a hex is centred, dragged and fitted in the room beside it.
func _map(panel: BandCityPanel) -> void:
	var layout: ScreenLayoutController = h._hud.screen_layout()
	var view: Node2D = MAP_VIEW_SCRIPT.new()
	h.add_child(view)
	view.display_snapshot({"grid": {"width": MAP_GRID.x, "height": MAP_GRID.y, "wrap_horizontal": false}})
	view.settle_layout()
	var forward := func() -> void: MAIN_SCRIPT.forward_screen_layout(layout, view, null)
	layout.layout_changed.connect(forward)
	forward.call()
	await h._settle()
	var solid := panel.card_rect()
	var clear: Rect2 = view._clear_local(layout.rect(ScreenLayout.CLEAR))
	var list_end: float = view.canvas_to_local(Vector2(solid.end.x, 0.0)).x
	h._assert_hud("the room the map centres in starts right of the list (%.0f past %.0f)" % [clear.position.x, list_end],
		clear.position.x >= list_end - PIXEL)

	view._fit_map_to_view()
	view.settle_layout()
	var drawn := Rect2(view.last_origin + view.base_bounds.position * view.last_hex_radius,
		view.base_bounds.size * view.last_hex_radius)
	h._assert_hud("fit shows the map over the whole room beside the list, from the same middle (%s over %s)" % [drawn, clear],
		drawn.grow(PIXEL).encloses(clear))
	var columns: float = MAP_VIEW_SCRIPT.SQRT3 * view.last_hex_radius
	view.queue_redraw()
	await h._settle()
	var from: float = view.last_origin.x + view._last_visible_col_start * columns
	var to: float = view.last_origin.x + view._last_visible_col_end * columns
	h._assert_hud("the small map's frame is the room beside the list (%.0f to %.0f, %.0f to %.0f)"
			% [from, to, clear.position.x, clear.end.x],
		absf(from - clear.position.x) <= PIXEL and absf(to - clear.end.x) <= PIXEL)

	view.zoom_factor = MAP_ZOOM
	view.settle_layout()
	view._apply_pan(Vector2(DRAG_FAR, 0.0))
	view.settle_layout()
	var half: float = columns * MAP_ZOOM * 0.5
	var row := MAP_GRID.y / 2
	var edge: Vector2 = view._hex_center_wrapped(0, row, view.last_hex_radius, view.last_origin)
	half = MAP_VIEW_SCRIPT.SQRT3 * view.last_hex_radius * 0.5
	h._assert_hud("a hex at the map's left edge can be dragged clear of the list (%.0f past %.0f)"
			% [edge.x - half, list_end], edge.x - half >= list_end)
	await h._save("list_left_edge_dragged_clear")

	view.selected_tile = Vector2i(MAP_GRID.x / 2, row)
	view.settle_layout()
	var under := Vector2(list_end * 0.5, clear.get_center().y)
	view._apply_pan(under - view._selected_box().get_center())
	view.settle_layout()
	var hidden: Rect2 = view._selected_box()
	view.glide_selection_into_view()
	await h._settle()
	view.settle_layout()
	var shown: Rect2 = view._selected_box()
	h._assert_hud("a picked hex under the list glides out beside it (%s to %s)" % [hidden, shown],
		hidden.position.x < list_end and shown.position.x >= list_end - PIXEL)
	layout.layout_changed.disconnect(forward)
	view.queue_free()
	await h.get_tree().process_frame
