class_name ProductionMarksRenderer
extends RefCounted

## **THE PRODUCTION CHANNEL'S MARKS ON THE MAP** — each of the player's camps outlined by what its bench
## orders are doing, drawn only while the active channel is one that brings panels without painting
## (`OverlayChannels.paints`), and for the player's own bands only.
##
## A camp hex's outline is split by its orders' states in proportion to how many orders are in each
## (`ProductionStates`: working, short of an input, short of hands); a bench with nothing queued is a
## faint whole outline. **Several bands on one hex merge into one outline** — the outline is the HEX's,
## so two benches' orders are summed rather than drawn on top of each other. Two rings sit outside it:
## a pale one on every hex that is making the good the panel has picked, a gold one on the hex whose
## bench is open. No badge and no icon: a busy hex has no room for one.
##
## **THE STATE IS `ProductionStates`', READ FROM `blocked_severity`; no reason text is ever matched.**
## The geometry is `HexPerimeter`, shared with `BandOverlayRenderer`.
##
## The controller pushes its two focus sets through `MapView.set_production_focus` (entities, not
## tiles, so the sets survive a band moving); this renderer resolves them to hexes at draw time.

var _view: Node = null
## Entity ids of the bands making the picked good, and the open band's (`-1` for none).
var _making: Dictionary = {}
var _open_entity: int = -1

func _init(view: Node) -> void:
	_view = view

func set_focus(making_entities: Array, open_entity: int) -> void:
	_making.clear()
	for entity in making_entities:
		_making[int(entity)] = true
	_open_entity = open_entity

## The player's camps, one record per hex: `{pos, counts, benched, making, open}`. Pure of drawing, so a
## harness asks the same question the renderer does — the marks-match-the-model assertion reads this.
func camps() -> Array[Dictionary]:
	var by_hex: Dictionary = {}
	for unit in _view.units:
		if not HudConst.is_player_unit(unit) or bool(unit.get("is_expedition", false)):
			continue
		var bench: Variant = unit.get(HudCraftingVocab.BAND_BENCH_KEY, {})
		if not (bench is Dictionary) or (bench as Dictionary).is_empty():
			continue
		var pos: Array = Array(unit.get("pos", []))
		if pos.size() < 2:
			continue
		var tile := Vector2i(int(pos[0]), int(pos[1]))
		var camp: Dictionary = by_hex.get(tile, {
			"pos": tile, "counts": _zero_counts(), "benched": 0, "making": false, "open": false})
		var counts: Dictionary = ProductionStates.counts_of_band(unit)
		for state in ProductionStates.ORDER_STATES:
			(camp["counts"] as Dictionary)[state] = int((camp["counts"] as Dictionary)[state]) + int(counts[state])
		camp["benched"] = int(camp["benched"]) + 1
		var entity := int(unit.get("entity", -1))
		camp["making"] = bool(camp["making"]) or _making.has(entity)
		camp["open"] = bool(camp["open"]) or (entity == _open_entity and entity >= 0)
		by_hex[tile] = camp
	var out: Array[Dictionary] = []
	for camp in by_hex.values():
		out.append(camp)
	return out

static func _zero_counts() -> Dictionary:
	var counts: Dictionary = {}
	for state in ProductionStates.ORDER_STATES:
		counts[state] = 0
	return counts

static func total_orders(camp: Dictionary) -> int:
	var total := 0
	for state in ProductionStates.ORDER_STATES:
		total += int((camp["counts"] as Dictionary)[state])
	return total

## `[{state, u0, u1}]` — the outline's segments as shares of the perimeter, in legend order, gaps
## between them when there is more than one. A camp with no orders yields `[]` (it draws idle).
static func segments_of(camp: Dictionary) -> Array[Dictionary]:
	var total := total_orders(camp)
	var out: Array[Dictionary] = []
	if total <= 0:
		return out
	var running := 0.0
	var present := 0
	for state in ProductionStates.ORDER_STATES:
		if int((camp["counts"] as Dictionary)[state]) > 0:
			present += 1
	var gap := HudProductionVocab.OUTLINE_SEGMENT_GAP if present > 1 else 0.0
	for state in ProductionStates.ORDER_STATES:
		var count := int((camp["counts"] as Dictionary)[state])
		if count <= 0:
			continue
		var share := float(count) / float(total)
		out.append({"state": state, "u0": running + gap * 0.5, "u1": running + share - gap * 0.5})
		running += share
	return out

func draw_marks(radius: float, origin: Vector2) -> void:
	if _view == null:
		return
	for camp in camps():
		var pos: Vector2i = camp["pos"]
		var hex: Vector2 = _view._hex_center_wrapped(pos.x, pos.y, radius, origin)
		_draw_camp(camp, hex, radius)

func _draw_camp(camp: Dictionary, hex: Vector2, radius: float) -> void:
	var width := maxf(HudProductionVocab.OUTLINE_WIDTH, radius * HudProductionVocab.OUTLINE_RADIUS_SHARE)
	var ring_width := maxf(HudProductionVocab.RING_WIDTH, radius * HudProductionVocab.RING_RADIUS_SHARE)
	var r := radius * HudProductionVocab.OUTLINE_INSET
	if bool(camp["making"]):
		_stroke(HexPerimeter.polyline(hex, radius * HudProductionVocab.RING_PICKED_INSET, 0.0, 1.0),
			HudStyle.INK, ring_width)
	if bool(camp["open"]):
		_stroke(HexPerimeter.polyline(hex, radius * HudProductionVocab.RING_OPEN_INSET, 0.0, 1.0),
			HudStyle.TRADE, ring_width)
	var segments := segments_of(camp)
	if segments.is_empty():
		# An idle bench is a faint WHOLE outline: no dark under-stroke, or it would read as the heaviest mark.
		_view.draw_polyline(HexPerimeter.polyline(hex, r, 0.0, 1.0),
			Color(HudStyle.INK, HudProductionVocab.OUTLINE_IDLE_ALPHA), width, true)
		return
	for segment in segments:
		_stroke(HexPerimeter.polyline(hex, r, float(segment["u0"]), float(segment["u1"])),
			ProductionStates.color_of(segment["state"]), width)

## A line with a dark under-stroke, so it reads on pale and dark ground alike.
func _stroke(line: PackedVector2Array, color: Color, width: float) -> void:
	_view.draw_polyline(line, Color(Color.BLACK, HudProductionVocab.OUTLINE_UNDER_ALPHA),
		width + HudProductionVocab.OUTLINE_UNDER_EXTRA, true)
	_view.draw_polyline(line, color, width, true)

## The channel's legend dict in the shape `OverlayLegend`'s ramp renders: one swatch row per state.
static func legend() -> Dictionary:
	var rows: Array = []
	for state in ProductionStates.ORDER_STATES:
		rows.append({"color": ProductionStates.color_of(state), "label": ProductionStates.label_of(state)})
	return {"rows": rows}
