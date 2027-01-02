extends RefCounted

## The events rows stood over the HUD as `Main` wires them: their height goes into the screen layout and
## the layout comes back to them. All-static.

const SCENE := preload("res://src/ui/EventDockPanel.tscn")
const LAYOUT_LINK_META := &"layout_link"

static func mount(h) -> EventDockPanel:
	var bar: EventDockPanel = SCENE.instantiate()
	h.add_child(bar)
	await h.get_tree().process_frame
	bar.height_changed.connect(
		func(height: float, glass: bool) -> void: h._hud.set_events_extent(height, glass))
	var push := func() -> void: h.MAIN_SCRIPT.forward_screen_layout(h._hud.screen_layout(), null, bar)
	bar.set_meta(LAYOUT_LINK_META, push)
	h._hud.screen_layout_changed.connect(push)
	h._hud.set_events_extent(bar.drawn_height(), true)
	push.call()
	return bar

static func release(h, bar: EventDockPanel) -> void:
	h._hud.screen_layout_changed.disconnect(bar.get_meta(LAYOUT_LINK_META))
	h._hud.set_events_extent(0.0, false)
	bar.queue_free()

## How far down the canvas the rows reach.
static func foot(h) -> float:
	return h._hud.screen_layout().events_rect().end.y
