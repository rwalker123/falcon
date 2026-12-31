extends RefCounted

## Where things stand (`ScreenLayoutController`): the corner with the bottom panel open on a small and
## a full canvas, the room the work bar stands in, the map's clear rect and glide, and a stage screen
## hiding the panel. The panel itself is not mounted: it is opened through the layout's own switch.
##
## One chapter of the `ui_preview` state walk, appended LAST in `CHAPTERS` so no earlier frame moves.

const EXPECTED_CHECKPOINTS := 32

const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")
const MAP_VIEW_SCRIPT := preload("res://src/scripts/MapView.gd")

const FULL_CANVAS := Vector2i(1920, 1080)
## The interface scale that takes a full window into the small layout.
const SMALL_SCALE := 1.5
const MAP_GRID := Vector2i(60, 40)
const MAP_ZOOM := 3.0
const ULTRAWIDE_CANVAS := Vector2i(3840, 1050)
## How far the clicked hex reaches under the small map.
const CORNER_OVERLAP := 12.0
const OFF_CENTRE_HEXES := 2.0
## Across the ultrawide: under the card once the window has shrunk about its middle.
const FOOT_ACROSS := 0.1
## Of the clear rect's width.
const FAR_PAN := 0.6
const NO_TILE := Vector2i(-1, -1)
const SMALL_WINDOW := Vector2i(1280, 800)
const RESIZE_SETTLES := 4
const HALF := 0.5
## In hex radii.
const RESIZE_SLACK := 0.2
## A hex in the middle of the map, so no map edge limits what can be brought into view.
const MAP_TILE := Vector2i(30, 20)
const PIXEL := 1.0
const REASON_COUNT := 4

var h

func run(harness) -> void:
	h = harness
	var layout: ScreenLayoutController = h._hud.screen_layout()
	h._hud.stage().reset()
	await _corner(layout, ClientSettings.UI_SCALE_DEFAULT, false)
	await _corner(layout, SMALL_SCALE, true)
	layout.set_panel_open(true)
	await h._settle()
	await _scale(ClientSettings.UI_SCALE_DEFAULT)
	await _map(layout)
	await _corner_click(layout)
	await _centre_and_resize(layout)
	await _resize_keeps_the_pick(layout)
	await _painting_click(layout)
	await _player_keeps_the_map(layout)
	h._canvas_size = FULL_CANVAS
	await h._settle()
	# The canvas changes let the panel's own pass close it again, there being nothing selected.
	layout.set_panel_open(true)
	await h._settle()
	await _stage(layout)
	layout.set_panel_open(false)
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._settle()

## The member is assigned, never `set_ui_scale`, which would write the settings file.
func _scale(value: float) -> void:
	ClientSettings.ui_scale = value
	ClientSettings.changed.emit()
	await h._settle()

func _corner(layout: ScreenLayoutController, scale: float, small: bool) -> void:
	h._canvas_size = FULL_CANVAS
	layout.set_panel_open(false)
	await _scale(scale)
	var tag := "scale %.2f" % scale
	h._assert_hud("%s: the layout is%s the small one (%s)"
			% [tag, "" if small else " not", h.get_viewport().get_visible_rect().size], layout.is_small() == small)
	var window: Rect2 = h.get_viewport().get_visible_rect()
	var orb: Rect2 = h._hud.turn_orb.get_global_rect()
	var nav: Rect2 = h._hud.nav_backing.get_global_rect()
	h._assert_hud("%s: the small map stands over the turn orb at the bottom right (%s, %s)" % [tag, nav, orb],
		h._hud.nav_backing.is_visible_in_tree() and nav.end.y <= orb.position.y + PIXEL
			and absf(orb.end.y - window.end.y) <= PIXEL and absf(orb.end.x - window.end.x) <= PIXEL
			and window.encloses(nav))
	layout.set_panel_open(true)
	await h._settle()
	orb = h._hud.turn_orb.get_global_rect()
	var panel := layout.rect(ScreenLayout.PANEL)
	if layout.is_small():
		h._assert_hud("%s: with the panel open the orb stands alone above it (orb %s, panel %s)" % [tag, orb, panel],
			not h._hud.nav_backing.visible and orb.end.y <= panel.position.y + PIXEL)
	else:
		h._assert_hud("%s: with the panel open the corner is clear of it (orb %s, panel %s)" % [tag, orb, panel],
			h._hud.nav_backing.visible and not orb.intersects(panel))
	h._assert_hud("%s: the work bar's room ends at the panel's top (%.0f, %.0f)"
			% [tag, layout.work_bar_room().end.y, panel.position.y],
		absf(layout.work_bar_room().end.y - panel.position.y) <= PIXEL)
	# A long list of reasons: an empty one opens no popover in the game.
	var reasons: Array = []
	for i in REASON_COUNT:
		reasons.append({"kind": "layout_probe_%d" % i, "severity": HudAttentionVocab.ATTENTION_SEVERITY_WARN,
			"icon": "!", "label": "Reason %d" % i, "detail": "A band wants a decision"})
	h._hud.turn_orb.set_attention(reasons)
	h._hud.turn_orb.open_popover()
	await h._settle()
	await h._save("layout_panel_open_%s" % ("small" if small else "full"))
	var popover: Rect2 = h._hud.turn_orb._popover.get_global_rect()
	h._assert_hud("%s: the orb's popover stays on screen and off the orb (%s)" % [tag, popover],
		h.get_viewport().get_visible_rect().encloses(popover)
			and not popover.intersects(h._hud.turn_orb.orb_rect()))
	h._hud.turn_orb._close_popover()
	h._hud.turn_orb.set_attention([])

## The map takes the clear rect: a focused hex stands in its middle, and a player's selection of a hex
## under the panel brings the whole hex into it, while one already in view moves nothing.
func _map(layout: ScreenLayoutController) -> void:
	var view: Node2D = MAP_VIEW_SCRIPT.new()
	h.add_child(view)
	view.display_snapshot({"grid": {"width": MAP_GRID.x, "height": MAP_GRID.y, "wrap_horizontal": false}})
	view.settle_layout()
	view.zoom_factor = MAP_ZOOM
	MAIN_SCRIPT.forward_screen_layout(layout, view, null)
	view.settle_layout()
	var clear := layout.rect(ScreenLayout.CLEAR)
	view.focus_on_tile(MAP_TILE.x, MAP_TILE.y)
	view.settle_layout()
	var at: Vector2 = view._hex_center_wrapped(MAP_TILE.x, MAP_TILE.y, view.last_hex_radius, view.last_origin)
	h._assert_hud("a focused hex stands in the middle of the clear rect (%s, %s)" % [at, clear.get_center()],
		at.distance_to(view._view_clear().get_center()) <= view.last_hex_radius)
	view.selected_tile = MAP_TILE
	var before: Vector2 = view.last_origin
	view.glide_selection_into_view()
	await h._settle()
	h._assert_hud("selecting a hex already in view moves nothing", view.last_origin.is_equal_approx(before))
	# Stand the selected hex under the panel, then select it.
	var cover: Rect2 = view._clear_local(layout.rect(ScreenLayout.PANEL_HIDES))
	at = view._hex_center_wrapped(MAP_TILE.x, MAP_TILE.y, view.last_hex_radius, view.last_origin)
	view._pan_by(cover.get_center() - at)
	view.settle_layout()
	view.glide_selection_into_view()
	await h._settle()
	view.settle_layout()
	at = view._hex_center_wrapped(MAP_TILE.x, MAP_TILE.y, view.last_hex_radius, view.last_origin)
	var half: Vector2 = Vector2(MAP_VIEW_SCRIPT.SQRT3 * 0.5, 1.0) * view.last_hex_radius
	var box := Rect2(at - half, half * 2.0)
	var area: Rect2 = view._view_clear()
	h._assert_hud("…one under the panel glides until the whole hex is clear of it (%s in %s)" % [box, area],
		area.grow(PIXEL).encloses(box) and not box.intersects(cover.grow(-PIXEL)))
	h._assert_hud("…by the least distance: it stops at the painting's top (%.0f, %.0f)" % [box.end.y, cover.position.y],
		absf(box.end.y - cover.position.y) <= PIXEL)
	view.queue_free()

## A card opening or closing centres the picked hex, unless the player has moved the map; a window that
## changes size keeps the same point in the middle of what can be seen.
func _centre_and_resize(layout: ScreenLayoutController) -> void:
	h._canvas_size = FULL_CANVAS
	await h._settle()
	await h._settle()
	var view: Node2D = MAP_VIEW_SCRIPT.new()
	h.add_child(view)
	view.display_snapshot({"grid": {"width": MAP_GRID.x, "height": MAP_GRID.y, "wrap_horizontal": false}})
	view.settle_layout()
	view.zoom_factor = MAP_ZOOM
	MAIN_SCRIPT.forward_screen_layout(layout, view, null)
	view.focus_on_tile(MAP_TILE.x, MAP_TILE.y)
	view.settle_layout()
	view.selected_tile = MAP_TILE
	view.glide_selection_into_view()
	await h._settle()
	var off := Vector2(view.last_hex_radius, view.last_hex_radius) * OFF_CENTRE_HEXES
	view._pan_by(off)
	view.settle_layout()
	view.centre_covered_selection()
	await h._settle()
	view.settle_layout()
	var gap := _hex_off_centre(view)
	h._assert_hud("a card opening or closing centres the picked hex, covered or not (%.0f off)" % gap,
		gap <= view.last_hex_radius)
	view._apply_pan(off)
	view.settle_layout()
	var left: Vector2 = view.last_origin
	view.centre_covered_selection()
	await h._settle()
	view.settle_layout()
	h._assert_hud("…but a map the player has moved stays where it was put (%s)" % (view.last_origin - left),
		view.last_origin.is_equal_approx(left))
	# A verb opens the card and jumps to its band in one press, before the narrower layout has arrived.
	view.centre_covered_selection()
	view.focus_and_select_tile(MAP_TILE.x, MAP_TILE.y)
	var full: Rect2 = layout.rect(ScreenLayout.CLEAR)
	view.set_clear_rect(Rect2(full.position + Vector2(full.size.x * HALF, 0.0), full.size * Vector2(HALF, 1.0)))
	await h._settle()
	view.settle_layout()
	h._assert_hud("a jump made as the card opens still centres in what is left (%.0f off)" % _hex_off_centre(view),
		_hex_off_centre(view) <= view.last_hex_radius)
	MAIN_SCRIPT.forward_screen_layout(layout, view, null)
	view.centre_covered_selection()
	await h._settle()
	view.settle_layout()
	view.selected_tile = NO_TILE
	var held: Vector2 = (view._view_clear().get_center() - view.last_origin) / view.last_hex_radius
	# As `Main` does: the new layout is forwarded as it arrives.
	var forward := func() -> void: MAIN_SCRIPT.forward_screen_layout(layout, view, null)
	layout.layout_changed.connect(forward)
	h._canvas_size = ULTRAWIDE_CANVAS
	for _i in range(RESIZE_SETTLES):
		await h._settle()
	view.settle_layout()
	var now: Vector2 = (view._view_clear().get_center() - view.last_origin) / view.last_hex_radius
	h._assert_hud("with nothing picked a resized window keeps the same point in the middle (%s, %s)" % [held, now],
		now.distance_to(held) <= RESIZE_SLACK)
	layout.layout_changed.disconnect(forward)
	view.queue_free()
	h._canvas_size = FULL_CANVAS
	await h._settle()

func _hex_off_centre(view: Node2D) -> float:
	var at: Vector2 = view._hex_center_wrapped(MAP_TILE.x, MAP_TILE.y, view.last_hex_radius, view.last_origin)
	return at.distance_to(view._view_clear().get_center())

## A hex picked while a resize settles, or left under something by one, ends clear of every cover.
func _resize_keeps_the_pick(layout: ScreenLayoutController) -> void:
	# The panel stands, as it does once a hex is picked.
	h._show_tile(BaseFx.food_tile_fixture())
	await _resize_holds_the_middle(layout)
	for picked_during: bool in [true, false]:
		h._canvas_size = ULTRAWIDE_CANVAS
		await h._settle()
		await h._settle()
		var view: Node2D = MAP_VIEW_SCRIPT.new()
		h.add_child(view)
		view.display_snapshot({"grid": {"width": MAP_GRID.x, "height": MAP_GRID.y, "wrap_horizontal": false}})
		view.settle_layout()
		view.zoom_factor = MAP_ZOOM
		var forward := func() -> void: MAIN_SCRIPT.forward_screen_layout(layout, view, null)
		layout.layout_changed.connect(forward)
		forward.call()
		view.focus_on_tile(MAP_TILE.x, MAP_TILE.y)
		view.settle_layout()
		# A hex at the far left, in sight now, which the card stands over once the window has shrunk.
		var area: Rect2 = view._view_clear()
		var foot := Vector2(area.position.x + area.size.x * FOOT_ACROSS, area.get_center().y)
		var tile: Vector2i = view._point_to_offset(foot)
		if not picked_during:
			view.selected_tile = tile
			await h._settle()
		h._canvas_size = SMALL_WINDOW
		if picked_during:
			await h.get_tree().process_frame
			view.selected_tile = tile
			view.glide_selection_into_view()
		for _i in range(RESIZE_SETTLES):
			await h._settle()
		view.settle_layout()
		var box: Rect2 = view._selected_box().grow(-PIXEL)
		var over: Array = view._covers.filter(func(cover: Rect2) -> bool:
			return cover.has_area() and view._clear_local(cover).intersects(box))
		h._assert_hud("%s ends clear of every cover (%s under %s)" % ["a hex picked as the window shrinks"
				if picked_during else "a picked hex the shrunk window would cover", box, over],
			over.is_empty() and view._clear_local(Rect2()).encloses(box))
		layout.layout_changed.disconnect(forward)
		view.queue_free()
	h._canvas_size = FULL_CANVAS
	h._hud.release_selection()
	await h._settle()

## A hex picked under the panel's painting, above its words, glides out from under the painting.
func _painting_click(layout: ScreenLayoutController) -> void:
	h._show_tile(BaseFx.food_tile_fixture())
	await h._settle()
	await h._settle()
	var view: Node2D = MAP_VIEW_SCRIPT.new()
	h.add_child(view)
	view.display_snapshot({"grid": {"width": MAP_GRID.x, "height": MAP_GRID.y, "wrap_horizontal": false}})
	view.settle_layout()
	view.zoom_factor = MAP_ZOOM
	MAIN_SCRIPT.forward_screen_layout(layout, view, null)
	view.focus_on_tile(MAP_TILE.x, MAP_TILE.y)
	view.settle_layout()
	view.selected_tile = MAP_TILE
	var painted: Rect2 = view._clear_local(layout.rect(ScreenLayout.PANEL))
	var words: Rect2 = view._clear_local(layout.panel_solid_rect())
	view._pan_by(Vector2(painted.get_center().x, (painted.position.y + words.position.y) * HALF)
		- view._selected_box().get_center())
	view.settle_layout()
	view.glide_selection_into_view()
	await h._settle()
	view.settle_layout()
	var box: Rect2 = view._selected_box()
	h._assert_hud("a hex picked under the painting glides out from under it (%s, painting from %.0f)"
			% [box, painted.position.y], box.end.y <= painted.position.y + PIXEL)
	view.queue_free()
	h._hud.release_selection()
	await h._settle()

## Once the player has moved the map, a resize, a closing card and a stage screen leave it where they put it.
func _player_keeps_the_map(layout: ScreenLayoutController) -> void:
	h._show_tile(BaseFx.food_tile_fixture())
	await h._settle()
	h._canvas_size = ULTRAWIDE_CANVAS
	await h._settle()
	await h._settle()
	var view: Node2D = MAP_VIEW_SCRIPT.new()
	h.add_child(view)
	view.display_snapshot({"grid": {"width": MAP_GRID.x, "height": MAP_GRID.y, "wrap_horizontal": false}})
	view.settle_layout()
	view.zoom_factor = MAP_ZOOM
	var forward := func() -> void: MAIN_SCRIPT.forward_screen_layout(layout, view, null)
	layout.layout_changed.connect(forward)
	forward.call()
	view.focus_on_tile(MAP_TILE.x, MAP_TILE.y)
	view.selected_tile = MAP_TILE
	view.glide_selection_into_view()
	await h._settle()
	view._apply_pan(Vector2(view._view_clear().size.x * FAR_PAN, 0.0))
	await h._settle()
	view.settle_layout()
	var held: Vector2 = (view._view_clear().get_center() - view.last_origin) / view.last_hex_radius
	h._canvas_size = SMALL_WINDOW
	for _i in range(RESIZE_SETTLES):
		await h._settle()
	view.settle_layout()
	var now: Vector2 = (view._view_clear().get_center() - view.last_origin) / view.last_hex_radius
	h._assert_hud("a resize does not go back to a hex the player panned away from (%s, %s)" % [held, now],
		now.distance_to(held) <= RESIZE_SLACK)
	# Wired as `Main` wires them.
	h._canvas_size = FULL_CANVAS
	await h._settle()
	layout.card_opened.connect(view.centre_covered_selection)
	layout.card_closed.connect(view.recentre_after_card)
	h._show_tile(BaseFx.food_tile_fixture())
	view.focus_on_tile(MAP_TILE.x, MAP_TILE.y)
	view.glide_selection_into_view()
	await h._settle()
	h._hud.set_detail_card_open(true)
	await h._settle()
	await h._settle()
	_pan_under(view, view._clear_local(layout.panel_solid_rect()))
	var heard := [0]
	var count := func() -> void: heard[0] += 1
	layout.card_opened.connect(count)
	layout.card_closed.connect(count)
	var left: Vector2 = view.last_origin
	h._hud.open_knowledge_panel()
	await h._settle()
	var drawn := layout.card_shown()
	h._hud.close_knowledge_panel()
	await h._settle()
	await h._settle()
	view.settle_layout()
	h._assert_hud("a stage screen coming and going opens and closes no card (%d, drawn under it %s, moved %s)"
			% [heard[0], drawn, view.last_origin - left],
		heard[0] == 0 and not drawn and layout.card_shown() and view.last_origin.is_equal_approx(left))
	left = view.last_origin
	h._hud.set_detail_card_open(false)
	await h._settle()
	await h._settle()
	view.settle_layout()
	h._assert_hud("closing the card leaves a map the player moved, its hex covered (%s)" % (view.last_origin - left),
		heard[0] == 1 and view.last_origin.is_equal_approx(left))
	for wire: Array in [[layout.card_opened, view.centre_covered_selection],
			[layout.card_closed, view.recentre_after_card], [layout.card_opened, count],
			[layout.card_closed, count], [layout.layout_changed, forward]]:
		(wire[0] as Signal).disconnect(wire[1])
	view.queue_free()
	h._hud.release_selection()
	await h._settle()

## The player drags the picked hex under `cover`.
func _pan_under(view: Node2D, cover: Rect2) -> void:
	view.settle_layout()
	view._apply_pan(cover.get_center() - view._selected_box().get_center())
	view.settle_layout()

## With nothing picked, a window that shrinks keeps the point that was in the middle.
func _resize_holds_the_middle(layout: ScreenLayoutController) -> void:
	h._canvas_size = ULTRAWIDE_CANVAS
	await h._settle()
	await h._settle()
	var view: Node2D = MAP_VIEW_SCRIPT.new()
	h.add_child(view)
	view.display_snapshot({"grid": {"width": MAP_GRID.x, "height": MAP_GRID.y, "wrap_horizontal": false}})
	view.settle_layout()
	view.zoom_factor = MAP_ZOOM
	var forward := func() -> void: MAIN_SCRIPT.forward_screen_layout(layout, view, null)
	layout.layout_changed.connect(forward)
	forward.call()
	view.focus_on_tile(MAP_TILE.x, MAP_TILE.y)
	await h._settle()
	var held: Vector2 = (view._view_clear().get_center() - view.last_origin) / view.last_hex_radius
	h._canvas_size = SMALL_WINDOW
	for _i in range(RESIZE_SETTLES):
		await h._settle()
	view.settle_layout()
	var now: Vector2 = (view._view_clear().get_center() - view.last_origin) / view.last_hex_radius
	h._assert_hud("a shrunk window keeps the same point in the middle (%s, %s)" % [held, now],
		now.distance_to(held) <= RESIZE_SLACK)
	layout.layout_changed.disconnect(forward)
	view.queue_free()

## A click on a hex just above the small map at the widest canvas: the map moves no further than clears it.
func _corner_click(layout: ScreenLayoutController) -> void:
	h._canvas_size = ULTRAWIDE_CANVAS
	await h._settle()
	await h._settle()
	var view: Node2D = MAP_VIEW_SCRIPT.new()
	h.add_child(view)
	view.display_snapshot({"grid": {"width": MAP_GRID.x, "height": MAP_GRID.y, "wrap_horizontal": false}})
	view.settle_layout()
	view.zoom_factor = MAP_ZOOM
	MAIN_SCRIPT.forward_screen_layout(layout, view, null)
	view.focus_on_tile(MAP_TILE.x, MAP_TILE.y)
	view.settle_layout()
	view.selected_tile = MAP_TILE
	var corner: Rect2 = view._clear_local(layout.covered_rects().back())
	var half: Vector2 = Vector2(MAP_VIEW_SCRIPT.SQRT3 * 0.5, 1.0) * view.last_hex_radius
	var at: Vector2 = view._hex_center_wrapped(MAP_TILE.x, MAP_TILE.y, view.last_hex_radius, view.last_origin)
	# Wholly on screen across, so only the small map is in its way.
	view._pan_by(Vector2(view._view_clear().end.x - half.x, corner.position.y - half.y + CORNER_OVERLAP) - at)
	view.settle_layout()
	var before: Vector2 = view.last_origin
	view.glide_selection_into_view()
	await h._settle()
	view.settle_layout()
	var moved: Vector2 = view.last_origin - before
	h._assert_hud("a hex just above the small map moves no further than clears it (%s for %.0f over)"
			% [moved, CORNER_OVERLAP],
		corner.has_area() and moved != Vector2.ZERO and moved.length() <= CORNER_OVERLAP + PIXEL)
	view.queue_free()

func _stage(layout: ScreenLayoutController) -> void:
	# A picked hex, so the panel's own pass keeps it up when the stage screen leaves.
	h._show_tile(BaseFx.food_tile_fixture())
	await h._settle()
	h._assert_hud("precondition: the panel is up", layout.panel_shown() and layout.panel_allowed())
	h._hud.open_knowledge_panel()
	await h._settle()
	h._assert_hud("a stage screen hides the panel", not layout.panel_shown() and not layout.panel_allowed())
	var region: Rect2 = h._hud.stage().stage_rect()
	h._assert_hud("…and stands clear of the turn orb (%s, %s)" % [region, h._hud.turn_orb.get_global_rect()],
		not region.grow(-PIXEL).intersects(h._hud.turn_orb.get_global_rect()))
	h._hud.close_knowledge_panel()
	await h._settle()
	h._assert_hud("…which comes back when it closes", layout.panel_shown())
	h._hud.release_selection()
	await h._settle()
