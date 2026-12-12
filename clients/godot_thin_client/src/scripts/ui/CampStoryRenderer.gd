class_name CampStoryRenderer
extends RefCounted

## **THE CAMP-UNDER-ATTACK MARKS ON THE MAP** (`docs/plan_battles.md`, "Camp under attack"), in the marker family
## (`.claude/rules/client/map-markers.md`): a dashed REACH RING round a camp an army is closing on and an ARROW from
## the army toward it, the occupier's FLAG over an occupied camp, and a BATTLEFIELD mark on a hex where a battle was
## fought, for `HudCampStoryVocab.BATTLEFIELD_MARK_TURNS` turns. MapView owns one and calls `draw_marks` after the unit
## symbols. The model is the story controller's `map_story()` (`{closing, occupied, battlefields}`), pushed whole.

var _view: MapView
var _story: Dictionary = {}

func _init(view: MapView) -> void:
	_view = view

func set_story(story: Dictionary) -> void:
	_story = story

func story() -> Dictionary:
	return _story

func reset() -> void:
	_story = {}

func draw_marks(radius: float, origin: Vector2) -> void:
	if _story.is_empty():
		return
	var step := sqrt(3.0) * radius
	for variant in _story.get("battlefields", []):
		var entry: Dictionary = variant
		var tile: Vector2i = entry["tile"]
		var center: Vector2 = _view._hex_center_wrapped(tile.x, tile.y, radius, origin)
		var fade := clampf(float(entry["turns_left"]) / float(HudCampStoryVocab.BATTLEFIELD_MARK_TURNS + 1), 0.0, 1.0)
		var ink := Color(HudStyle.DANGER, HudCampStoryVocab.BATTLEFIELD_MARK_ALPHA * fade)
		_view.draw_arc(center, radius * HudCampStoryVocab.BATTLEFIELD_RING_RADIUS_SHARE, 0.0, TAU, 32, ink,
			HudCampStoryVocab.BATTLEFIELD_RING_WIDTH)
		var arm := radius * HudCampStoryVocab.BATTLEFIELD_RING_RADIUS_SHARE * 0.5
		_view.draw_line(center + Vector2(-arm, -arm), center + Vector2(arm, arm), ink, HudCampStoryVocab.BATTLEFIELD_RING_WIDTH)
		_view.draw_line(center + Vector2(-arm, arm), center + Vector2(arm, -arm), ink, HudCampStoryVocab.BATTLEFIELD_RING_WIDTH)
	for variant in _story.get("closing", []):
		var entry: Dictionary = variant
		var from_tile: Vector2i = entry["from"]
		var to_tile: Vector2i = entry["to"]
		var camp: Vector2 = _view._hex_center_wrapped(to_tile.x, to_tile.y, radius, origin)
		var army: Vector2 = _view._hex_center_wrapped(from_tile.x, from_tile.y, radius, origin)
		_draw_dashed_ring(camp, step * HudCampStoryVocab.REACH_RING_HEXES, HudStyle.WARN)
		_draw_arrow(army, camp, step, HudStyle.DANGER)
	for tile_variant in _story.get("occupied", []):
		var tile: Vector2i = tile_variant
		_draw_flag(_view._hex_center_wrapped(tile.x, tile.y, radius, origin), radius)

func _draw_dashed_ring(center: Vector2, ring_radius: float, ink: Color) -> void:
	var dashes := maxi(int(TAU * ring_radius / (HudCampStoryVocab.REACH_RING_DASH * 2.0)), 8)
	var span := TAU / float(dashes)
	for i in range(dashes):
		var start := span * float(i)
		_view.draw_arc(center, ring_radius, start, start + span * 0.55, 6, ink, HudCampStoryVocab.REACH_RING_WIDTH)

func _draw_arrow(from: Vector2, to: Vector2, step: float, ink: Color) -> void:
	var delta := to - from
	if delta.length() < 1.0:
		return
	var direction := delta.normalized()
	var tip := to - direction * step * HudCampStoryVocab.ARROW_GAP_HEXES
	var tail := from + direction * step * HudCampStoryVocab.ARROW_GAP_HEXES * 0.5
	if (tip - tail).dot(direction) <= 0.0:
		return
	_view.draw_dashed_line(tail, tip, ink, HudCampStoryVocab.ARROW_WIDTH, HudCampStoryVocab.REACH_RING_DASH)
	var side := Vector2(-direction.y, direction.x)
	var head := HudCampStoryVocab.ARROW_HEAD
	_view.draw_colored_polygon(PackedVector2Array([tip + direction * head * 0.6,
		tip - direction * head * 0.4 + side * head * 0.5, tip - direction * head * 0.4 - side * head * 0.5]), ink)

## The occupier's flag: a pole and a pennant above the camp token.
func _draw_flag(center: Vector2, radius: float) -> void:
	var base := center + Vector2(0.0, -radius * 0.4)
	var top := base + Vector2(0.0, -radius * HudCampStoryVocab.FLAG_HEIGHT)
	_view.draw_line(base, top, HudStyle.INK, HudCampStoryVocab.REACH_RING_WIDTH)
	_view.draw_colored_polygon(PackedVector2Array([top, top + Vector2(radius * 0.55, radius * 0.18),
		top + Vector2(0.0, radius * 0.36)]), HudStyle.THREAT_ACCENT)
