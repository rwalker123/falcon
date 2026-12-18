class_name PlaytestStrokeAddress
extends RefCounted

## **WHAT A RED STROKE POINTS AT** — the pure half of the playtest report (issue #1102). Everything here
## is a function of data captured at the moment F1 was pressed (a list of control rects, a map view
## state), so a stroke drawn seconds later is resolved against the frame the player was looking at, not
## against whatever the snapshot stream has done since.
##
## Strokes live in the captured image's PIXEL space; nothing here knows about the interface scale.

## A stroke whose end lies within this many image pixels of its start counts as a closed loop: the
## player circled something, so the address is what is INSIDE it rather than what it crosses.
const CLOSED_STROKE_GAP_PX := 48.0
## ...or within this fraction of the stroke's bbox diagonal, so a big, loose circle still closes.
const CLOSED_STROKE_GAP_FRACTION := 0.25
## A hand-drawn circle usually OVERSHOOTS and crosses itself, which leaves its end far from its start.
## A crossing between two segments at least this many apart closes the loop at the crossing (nearer
## pairs are the jitter of a slow pen, not a loop).
const LOOP_MIN_SEGMENT_SPAN := 3
## Candidate-hex sampling step, in image pixels. A hex is far wider than this at any playable zoom, so
## a grid of probes over the bbox lands in every hex the bbox touches.
const HEX_SAMPLE_STEP_PX := 12.0
## Most hexes a stroke lists in full; the total is recorded beside them.
const MAX_HEXES_LISTED := 24
## Ancestor names kept in a UI address chain (nearest ancestor last).
const MAX_CHAIN_DEPTH := 6

const KIND_UI := "ui"
const KIND_MAP := "map"
const KIND_NONE := "none"

static func bbox(points: PackedVector2Array) -> Rect2:
	if points.is_empty():
		return Rect2()
	var low := points[0]
	var high := points[0]
	for p in points:
		low = Vector2(minf(low.x, p.x), minf(low.y, p.y))
		high = Vector2(maxf(high.x, p.x), maxf(high.y, p.y))
	return Rect2(low, high - low)

static func centroid(points: PackedVector2Array) -> Vector2:
	if points.is_empty():
		return Vector2.ZERO
	var sum := Vector2.ZERO
	for p in points:
		sum += p
	return sum / float(points.size())

static func is_closed(points: PackedVector2Array) -> bool:
	return not loop_polygon(points).is_empty()

## The loop a stroke encloses, or an empty array for an open stroke. A self-crossing stroke encloses the
## part between its FIRST crossing (the overshoot past it is ignored); otherwise a stroke whose end comes
## back near its start encloses all of it.
static func loop_polygon(points: PackedVector2Array) -> PackedVector2Array:
	if points.size() < 3:
		return PackedVector2Array()
	for j in range(2, points.size() - 1):
		for i in range(0, j - LOOP_MIN_SEGMENT_SPAN + 1):
			var crossing: Variant = Geometry2D.segment_intersects_segment(points[i], points[i + 1], points[j], points[j + 1])
			if crossing != null:
				var loop := PackedVector2Array([crossing])
				loop.append_array(points.slice(i + 1, j + 1))
				return loop
	var gap := points[0].distance_to(points[points.size() - 1])
	var diagonal := bbox(points).size.length()
	if gap <= maxf(CLOSED_STROKE_GAP_PX, diagonal * CLOSED_STROKE_GAP_FRACTION):
		return points
	return PackedVector2Array()

## The deepest captured control whose rect holds `point`, or `{}`. `controls` is in tree order
## (parents before children, layers ascending), so the LAST hit is the deepest and topmost.
static func ui_hit(controls: Array, point: Vector2) -> Dictionary:
	var hit := {}
	for entry in controls:
		var rect: Rect2 = entry["rect"]
		if rect.has_point(point):
			hit = entry
	return hit

## The ui-address block for a hit (`{}` in -> `{}` out).
static func ui_address(hit: Dictionary) -> Dictionary:
	if hit.is_empty():
		return {}
	var chain: Array = hit.get("chain", []).duplicate()
	chain.append(hit.get("name", ""))
	if chain.size() > MAX_CHAIN_DEPTH:
		chain = chain.slice(chain.size() - MAX_CHAIN_DEPTH)
	# `chain` ends WITH the control, and is exactly the form `PlaytestControlLookup.find` accepts.
	return {
		"path": hit.get("path", ""),
		"name": hit.get("name", ""),
		"class": hit.get("class", ""),
		"text": hit.get("text", ""),
		"chain": PlaytestControlLookup.CHAIN_SEPARATOR.join(PackedStringArray(chain)),
	}

## The hexes a stroke addresses. `hex_at` maps an image-pixel point to a `Vector2i` data hex (negative
## when off the grid); `hex_center` maps a hex back to its image-pixel centre. A closed stroke yields the
## hexes whose centres fall inside the loop, an open one the hexes it passes over, in the order met.
static func hexes_for_stroke(points: PackedVector2Array, hex_at: Callable, hex_center: Callable) -> Array[Vector2i]:
	var found: Array[Vector2i] = []
	var seen := {}
	if points.is_empty():
		return found
	var loop := loop_polygon(points)
	if not loop.is_empty():
		var box := bbox(loop)
		var y := box.position.y
		while y <= box.end.y + HEX_SAMPLE_STEP_PX:
			var x := box.position.x
			while x <= box.end.x + HEX_SAMPLE_STEP_PX:
				var hex: Vector2i = hex_at.call(Vector2(x, y))
				if hex.x >= 0 and hex.y >= 0 and not seen.has(hex):
					seen[hex] = true
					var center: Vector2 = hex_center.call(hex)
					if Geometry2D.is_point_in_polygon(center, loop):
						found.append(hex)
				x += HEX_SAMPLE_STEP_PX
			y += HEX_SAMPLE_STEP_PX
		# A loop drawn tight around a marker can miss every hex centre: it points at the hex it surrounds.
		if found.is_empty():
			var middle: Vector2i = hex_at.call(centroid(loop))
			if middle.x >= 0 and middle.y >= 0:
				found.append(middle)
		return found
	for i in range(points.size()):
		var from := points[maxi(i - 1, 0)]
		var to := points[i]
		var steps := maxi(int(ceil(from.distance_to(to) / HEX_SAMPLE_STEP_PX)), 1)
		for s in range(1, steps + 1):
			var probe := from.lerp(to, float(s) / float(steps))
			var hex: Vector2i = hex_at.call(probe)
			if hex.x >= 0 and hex.y >= 0 and not seen.has(hex):
				seen[hex] = true
				found.append(hex)
	return found

## One stroke's full address entry. `view` is `{hex_at, hex_center, describe}` Callables, or `{}` when
## there is no map (a harness, a menu). UI first, map otherwise.
static func address_for(points: PackedVector2Array, controls: Array, view: Dictionary) -> Dictionary:
	var entry := {
		"bbox": _rect_json(bbox(points)),
		"centroid": _vec_json(centroid(points)),
		"closed": is_closed(points),
		"point_count": points.size(),
		"kind": KIND_NONE,
	}
	var hit := ui_hit(controls, centroid(points))
	if not hit.is_empty():
		entry["kind"] = KIND_UI
		entry["ui"] = ui_address(hit)
		return entry
	if view.is_empty():
		return entry
	var hexes := hexes_for_stroke(points, view["hex_at"], view["hex_center"])
	entry["kind"] = KIND_MAP
	entry["hex_total"] = hexes.size()
	var listed: Array = []
	for hex in hexes.slice(0, MAX_HEXES_LISTED):
		var row: Dictionary = view["describe"].call(hex)
		row["hex"] = "%d,%d" % [hex.x, hex.y]
		listed.append(row)
	entry["hexes"] = listed
	return entry

static func _vec_json(v: Vector2) -> Array:
	return [snappedf(v.x, 0.1), snappedf(v.y, 0.1)]

static func _rect_json(r: Rect2) -> Array:
	return [snappedf(r.position.x, 0.1), snappedf(r.position.y, 0.1),
		snappedf(r.size.x, 0.1), snappedf(r.size.y, 0.1)]
