class_name CampStoryRenderer
extends RefCounted

## **THE CAMP-UNDER-ATTACK MARKS ON THE MAP** (`docs/plan_battles.md`, "Camp under attack"), in the marker family
## (`.claude/rules/client/map-markers.md`): an amber OUTLINE in the hex of a camp an army is closing on and an ARROW from
## the army toward it, the occupier's FLAG over an occupied camp, and every hex holding a battle this turn drawn as a BATTLE --
## large crossed swords, a double outline and a wash IN the hex itself, behind the band token, taking no slot. MapView owns one
## and calls `draw_battlefields` before the band tokens and `draw_marks` after the unit symbols. The model is the story
## controller's `map_story()` (`{closing, occupied, battlefields: [{id, tile, state}]}`), pushed whole.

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

## The threatened camps' outlines, the arrows and the flags (drawn after the unit symbols). The BATTLES are not here: a battle is drawn INTO its hex,
## behind the band token, by `draw_battlefields`.
func draw_marks(radius: float, origin: Vector2) -> void:
	if _story.is_empty():
		return
	var step := sqrt(3.0) * radius
	for tile: Vector2i in threatened_camps():
		_draw_outline(_view._hex_center_wrapped(tile.x, tile.y, radius, origin), radius, HudCampStoryVocab.THREAT_OUTLINE_INSET,
			HudCampStoryVocab.THREAT_OUTLINE_WIDTH, HudStyle.WARN)
	for variant in _story.get("closing", []):
		var entry: Dictionary = variant
		var from_tile: Vector2i = entry["from"]
		var to_tile: Vector2i = entry["to"]
		var camp: Vector2 = _view._hex_center_wrapped(to_tile.x, to_tile.y, radius, origin)
		var army: Vector2 = _view._hex_center_wrapped(from_tile.x, from_tile.y, radius, origin)
		_draw_arrow(army, camp, step, HudStyle.DANGER)
	for tile_variant in _story.get("occupied", []):
		var tile: Vector2i = tile_variant
		_draw_flag(_view._hex_center_wrapped(tile.x, tile.y, radius, origin), radius)

## The camps an army is closing on, each once however many come. A camp whose hex holds a battle is left to the battle's own mark.
func threatened_camps() -> Array:
	var fought := battle_hexes().map(func(hex: Dictionary) -> Vector2i: return hex["tile"])
	var out: Array = []
	for entry: Dictionary in _story.get("closing", []):
		var tile: Vector2i = entry["to"]
		if not out.has(tile) and not fought.has(tile):
			out.append(tile)
	return out

# ---- the battle, drawn INTO its hex ------------------------------------------------------------------------------

## How much detail the hex has room for, from the SAME hex radii the map already drops detail at: NEAR while the unit icons show
## (`MapView.ICON_MIN_DETAIL_RADIUS`), FAR below that, REGION once a hex is a few pixels
## (`MapView.TEMPERATURE_HATCH_MIN_RADIUS`, the smallest threshold the map has).
enum Detail { NEAR, FAR, REGION }

static func detail_for(hex_radius: float) -> Detail:
	if hex_radius >= MapView.ICON_MIN_DETAIL_RADIUS:
		return Detail.NEAR
	if hex_radius >= MapView.TEMPERATURE_HATCH_MIN_RADIUS:
		return Detail.FAR
	return Detail.REGION

## One entry per hex that holds a battle: `{tile, state}`, the loudest state when two share a hex.
func battle_hexes() -> Array:
	var by_tile: Dictionary = {}
	for variant in _story.get("battlefields", []):
		var mark: Dictionary = variant
		var tile: Vector2i = mark["tile"]
		var state := String(mark.get(HudCampStoryVocab.BATTLE_STATE_KEY, HudCampStoryVocab.BATTLE_STATE_FIGHTING))
		if not by_tile.has(tile) or _rank(state) < _rank(String(by_tile[tile])):
			by_tile[tile] = state
	var out: Array = []
	for tile in by_tile:
		out.append({"tile": tile, HudCampStoryVocab.BATTLE_STATE_KEY: by_tile[tile]})
	return out

## Whether some held battle is still being fought: the map's pulse clock runs (and redraws) only then.
func has_fighting() -> bool:
	for hex in battle_hexes():
		if String((hex as Dictionary)[HudCampStoryVocab.BATTLE_STATE_KEY]) == HudCampStoryVocab.BATTLE_STATE_FIGHTING:
			return true
	return false

static func _rank(state: String) -> int:
	var rank := HudCampStoryVocab.BATTLE_STATE_PRECEDENCE.find(state)
	return rank if rank >= 0 else HudCampStoryVocab.BATTLE_STATE_PRECEDENCE.size()

## The state's ink: danger while fighting, the gold held, a darkened red fallen, grey watching.
static func state_ink(state: String) -> Color:
	match state:
		HudCampStoryVocab.BATTLE_STATE_HELD, HudCampStoryVocab.BATTLE_STATE_LINE_BROKE:
			return HudStyle.WARN
		HudCampStoryVocab.BATTLE_STATE_FALLEN:
			return HudStyle.DANGER.darkened(HudCampStoryVocab.BATTLE_FALLEN_DARKEN)
		HudCampStoryVocab.BATTLE_STATE_WATCHING:
			return HudStyle.INK_DIM
	return HudStyle.DANGER

## A fighting mark's pulse, 0..1, from the map's `_symbol_time` clock; a still mark is at 1.
func _pulse(state: String) -> float:
	if state != HudCampStoryVocab.BATTLE_STATE_FIGHTING:
		return 1.0
	return 0.5 + 0.5 * sin(_view._symbol_time * TAU / HudCampStoryVocab.BATTLE_PULSE_PERIOD)

## The alphas of a state at a zoom, as `{sword, wash, fill, stroke}`: a fighting mark swings between the vocab's min and max with
## `pulse`, the others hold still.
static func alphas(state: String, detail: Detail, pulse: float) -> Dictionary:
	var fighting := state == HudCampStoryVocab.BATTLE_STATE_FIGHTING
	var sword := HudCampStoryVocab.BATTLE_SWORD_ALPHA_NEAR if detail == Detail.NEAR else HudCampStoryVocab.BATTLE_SWORD_ALPHA_FAR
	var wash := 0.0
	if fighting:
		sword = lerpf(HudCampStoryVocab.BATTLE_SWORD_PULSE_NEAR_MIN, HudCampStoryVocab.BATTLE_SWORD_PULSE_NEAR_MAX, pulse) \
			if detail == Detail.NEAR else lerpf(HudCampStoryVocab.BATTLE_SWORD_PULSE_FAR_MIN,
				HudCampStoryVocab.BATTLE_SWORD_PULSE_FAR_MAX, pulse)
		wash = lerpf(HudCampStoryVocab.BATTLE_WASH_PULSE_MIN, HudCampStoryVocab.BATTLE_WASH_PULSE_MAX, pulse)
	elif state == HudCampStoryVocab.BATTLE_STATE_FALLEN:
		wash = HudCampStoryVocab.BATTLE_WASH_FALLEN_ALPHA
	if detail == Detail.FAR:
		wash = maxf(wash, HudCampStoryVocab.BATTLE_WASH_FAR_FLOOR)
	var fill := HudCampStoryVocab.BATTLE_REGION_FILL_ALPHA
	if fighting:
		fill = lerpf(HudCampStoryVocab.BATTLE_REGION_PULSE_MIN, HudCampStoryVocab.BATTLE_REGION_PULSE_MAX, pulse)
	var stroke := lerpf(HudCampStoryVocab.BATTLE_OUTLINE_PULSE_MIN, HudCampStoryVocab.BATTLE_OUTLINE_PULSE_MAX, pulse) \
		if fighting else 1.0
	return {"sword": sword, "wash": wash, "fill": fill, "stroke": stroke}

## **EVERY BATTLE, DRAWN INTO ITS HEX** and called BEFORE the band tokens so the swords sit behind the token, its label and the
## corner icons: the state's wash, large crossed swords centred in the hex, and a double line just inside its edge. At REGION
## zoom the hex is a few pixels: no swords, the hex fills with the state's colour and one line marks its edge.
func draw_battlefields(radius: float, origin: Vector2) -> void:
	if _story.is_empty():
		return
	var detail := detail_for(radius)
	for variant in battle_hexes():
		var hex: Dictionary = variant
		var tile: Vector2i = hex["tile"]
		var state := String(hex[HudCampStoryVocab.BATTLE_STATE_KEY])
		var centre: Vector2 = _view._hex_center_wrapped(tile.x, tile.y, radius, origin)
		var ink := state_ink(state)
		var level := alphas(state, detail, _pulse(state))
		if detail == Detail.REGION:
			_view.draw_colored_polygon(_view._hex_points(centre, radius), Color(ink, float(level["fill"])))
			_draw_outline(centre, radius, 0.0, HudCampStoryVocab.BATTLE_OUTLINE_OUTER_WIDTH, Color(ink, float(level["stroke"])),
				state)
			continue
		var wash_ink := HudStyle.GROUND if state == HudCampStoryVocab.BATTLE_STATE_FALLEN else ink
		if float(level["wash"]) > 0.0:
			_view.draw_colored_polygon(_view._hex_points(centre, radius), Color(wash_ink, float(level["wash"])))
		_draw_swords(centre, radius, Color(ink, float(level["sword"])))
		var stroke := float(level["stroke"])
		_draw_outline(centre, radius, HudCampStoryVocab.BATTLE_OUTLINE_OUTER_INSET, HudCampStoryVocab.BATTLE_OUTLINE_OUTER_WIDTH,
			Color(ink, stroke), state)
		_draw_outline(centre, radius, HudCampStoryVocab.BATTLE_OUTLINE_INNER_INSET, HudCampStoryVocab.BATTLE_OUTLINE_INNER_WIDTH,
			Color(ink, stroke * HudCampStoryVocab.BATTLE_OUTLINE_INNER_ALPHA), state)

## One outline `inset` px inside the hex's corners, a constant `width` on screen at every zoom (dashed for an onlooker's fight).
func _draw_outline(centre: Vector2, radius: float, inset: float, width: float, ink: Color, state: String = "") -> void:
	var corners: PackedVector2Array = _view._hex_points(centre, maxf(radius - inset, 0.0), true)
	if state == HudCampStoryVocab.BATTLE_STATE_WATCHING:
		for i in range(corners.size() - 1):
			_view.draw_dashed_line(corners[i], corners[i + 1], ink, width, HudCampStoryVocab.BATTLE_DASH_LENGTH)
		return
	_view.draw_polyline(corners, ink, width, true)

## Two swords rotated plus and minus 45 degrees, each a blade, guard, grip and pommel, scaled to the hex. Each is drawn first in the
## dark ground ink, filled and stroked `BATTLE_SWORD_EDGE_PX` (screen px) wide, at the sword's own alpha, so the coloured sword
## over it keeps an edge on any terrain.
func _draw_swords(centre: Vector2, radius: float, ink: Color) -> void:
	var scale := radius / HudCampStoryVocab.BATTLE_SWORD_DESIGN_RADIUS
	var edge := Color(HudStyle.GROUND, ink.a)
	var stroke := 2.0 * HudCampStoryVocab.BATTLE_SWORD_EDGE_PX / scale
	var blade := PackedVector2Array(HudCampStoryVocab.BATTLE_SWORD_BLADE)
	var closed_blade := blade.duplicate()
	closed_blade.append(blade[0])
	for angle in [HudCampStoryVocab.BATTLE_SWORD_ANGLE, -HudCampStoryVocab.BATTLE_SWORD_ANGLE]:
		_view.draw_set_transform(centre, float(angle), Vector2(scale, scale))
		_view.draw_colored_polygon(blade, edge)
		_view.draw_polyline(closed_blade, edge, stroke, true)
		for rect in [HudCampStoryVocab.BATTLE_SWORD_GUARD, HudCampStoryVocab.BATTLE_SWORD_GRIP]:
			_view.draw_rect(rect, edge)
			_view.draw_rect(rect, edge, false, stroke)
		_view.draw_circle(HudCampStoryVocab.BATTLE_SWORD_POMMEL_CENTRE,
			HudCampStoryVocab.BATTLE_SWORD_POMMEL_RADIUS + stroke * 0.5, edge)
		_view.draw_colored_polygon(blade, ink)
		_view.draw_rect(HudCampStoryVocab.BATTLE_SWORD_GUARD, ink)
		_view.draw_rect(HudCampStoryVocab.BATTLE_SWORD_GRIP, ink)
		_view.draw_circle(HudCampStoryVocab.BATTLE_SWORD_POMMEL_CENTRE, HudCampStoryVocab.BATTLE_SWORD_POMMEL_RADIUS, ink)
	_view.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

func _draw_arrow(from: Vector2, to: Vector2, step: float, ink: Color) -> void:
	var delta := to - from
	if delta.length() < 1.0:
		return
	var direction := delta.normalized()
	var tip := to - direction * step * HudCampStoryVocab.ARROW_GAP_HEXES
	var tail := from + direction * step * HudCampStoryVocab.ARROW_GAP_HEXES * 0.5
	if (tip - tail).dot(direction) <= 0.0:
		return
	_view.draw_dashed_line(tail, tip, ink, HudCampStoryVocab.ARROW_WIDTH, HudCampStoryVocab.ARROW_DASH)
	var side := Vector2(-direction.y, direction.x)
	var head := HudCampStoryVocab.ARROW_HEAD
	_view.draw_colored_polygon(PackedVector2Array([tip + direction * head * 0.6,
		tip - direction * head * 0.4 + side * head * 0.5, tip - direction * head * 0.4 - side * head * 0.5]), ink)

## The occupier's flag: a pole and a pennant above the camp token.
func _draw_flag(center: Vector2, radius: float) -> void:
	var base := center + Vector2(0.0, -radius * 0.4)
	var top := base + Vector2(0.0, -radius * HudCampStoryVocab.FLAG_HEIGHT)
	_view.draw_line(base, top, HudStyle.INK, HudCampStoryVocab.FLAG_POLE_WIDTH)
	_view.draw_colored_polygon(PackedVector2Array([top, top + Vector2(radius * 0.55, radius * 0.18),
		top + Vector2(0.0, radius * 0.36)]), HudStyle.THREAT_ACCENT)
