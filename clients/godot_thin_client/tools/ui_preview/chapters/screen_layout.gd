extends RefCounted

## Where things stand (`ScreenLayoutController`): the corner with the bottom panel open on a small and
## a full canvas, the room the work bar stands in, the map's clear rect and glide, and a stage screen
## hiding the panel. The panel itself is not mounted: it is opened through the layout's own switch.
##
## One chapter of the `ui_preview` state walk, appended LAST in `CHAPTERS` so no earlier frame moves.

const EXPECTED_CHECKPOINTS := 20

const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const MAP_VIEW_SCRIPT := preload("res://src/scripts/MapView.gd")

const FULL_CANVAS := Vector2i(1920, 1080)
## The interface scale that takes a full window into the small layout.
const SMALL_SCALE := 1.5
const MAP_GRID := Vector2i(60, 40)
const MAP_ZOOM := 3.0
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
	var cover: Rect2 = view._clear_local(layout.panel_solid_rect())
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
	h._assert_hud("…by the least distance: it stops at the clear rect's foot (%.0f, %.0f)" % [box.end.y, area.end.y],
		absf(box.end.y - area.end.y) <= PIXEL)
	view.queue_free()

func _stage(layout: ScreenLayoutController) -> void:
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
