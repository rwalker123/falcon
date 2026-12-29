class_name HexRegionBorder
extends RefCounted

## **THE OUTER BORDER OF A GROUP OF HEXES, ONE HEX AT A TIME** (#844). All-`static`. A hex draws only the edges its own
## group does not continue across, so touching hexes share one border and a lone hex keeps its whole outline. The line runs
## INSIDE the hex by `inset` of the radius: two groups that touch each keep their own line on their own side.

const SQRT3 := 1.7320508
## Hexes in one group count as touching when their drawn centres are within this share of one hex step, so a hex drawn on
## another wrap image of the map never opens an edge toward nothing.
const TOUCH_TOLERANCE := 0.1
## What the caller's `inset_of` answers for a hex outside the group.
const NOT_IN_GROUP := -1.0
## The axial step across edge `i` (corner `i` to corner `i + 1` of `WarnHexMark.hex_corners`): SE, SW, W, NW, NE, E.
const EDGE_AXIAL: Array[Vector2i] = [
	Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 0), Vector2i(0, -1), Vector2i(1, -1), Vector2i(1, 0),
]


## The hex across `edge` of `hex` (odd-r). `wrap_width` > 0 folds the column round the map.
static func neighbour(hex: Vector2i, edge: int, wrap_width: int) -> Vector2i:
	var q := hex.x - ((hex.y - (hex.y & 1)) >> 1) + EDGE_AXIAL[edge].x
	var row := hex.y + EDGE_AXIAL[edge].y
	var col := q + ((row - (row & 1)) >> 1)
	return Vector2i(posmod(col, wrap_width) if wrap_width > 0 else col, row)


## Do two drawn centres sit one hex step apart?
static func touches(a: Vector2, b: Vector2, radius: float) -> bool:
	return absf(a.distance_to(b) - SQRT3 * radius) <= SQRT3 * radius * TOUCH_TOLERANCE


## The border runs of one hex, each a polyline (a closed one when no neighbour is in the group, none when all six are).
## `inset_of.call(edge) -> float` answers the inset of the group's hex across that edge, or `NOT_IN_GROUP`.
static func runs(centre: Vector2, radius: float, inset: float, inset_of: Callable) -> Array[PackedVector2Array]:
	var corners := WarnHexMark.hex_corners(centre, radius)
	var count := corners.size()
	var across: Array[float] = []
	var first_shared := -1
	for edge in count:
		across.append(float(inset_of.call(edge)))
		if first_shared < 0 and across[edge] != NOT_IN_GROUP:
			first_shared = edge
	var found: Array[PackedVector2Array] = []
	if first_shared < 0:
		var whole := WarnHexMark.hex_corners(centre, radius * (1.0 - inset))
		whole.append(whole[0])
		found.append(whole)
		return found
	var run := PackedVector2Array()
	for step in range(1, count + 1):
		var edge := (first_shared + step) % count
		if across[edge] != NOT_IN_GROUP:
			if not run.is_empty():
				found.append(run)
				run = PackedVector2Array()
			continue
		if run.is_empty():
			run.append(_corner(corners, centre, edge, posmod(edge - 1, count), inset, across))
		run.append(_corner(corners, centre, (edge + 1) % count, (edge + 1) % count, inset, across))
	return found


## The end of an open edge at corner `at`, where `beside` is the hex's other edge there. Open too: the inset corner. Shared
## with the group: a point ON that shared edge, which the neighbour's own run also ends at, so the border carries on unbroken.
static func _corner(corners: PackedVector2Array, centre: Vector2, at: int, beside: int, inset: float, across: Array[float]) -> Vector2:
	if across[beside] == NOT_IN_GROUP:
		return corners[at].lerp(centre, inset)
	var count := corners.size()
	var other := corners[beside] if beside != at else corners[(beside + 1) % count]
	return corners[at].lerp(other, maxf(inset, across[beside]))
