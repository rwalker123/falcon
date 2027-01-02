class_name KnownLand
extends RefCounted

## **The land the player knows, cut at its widest empty run of columns.** The one place that says
## where a wrapping world is opened out flat: the small map, its view frame, presses, drags, the map
## view and the pan limits all read this. `cut` is the first column shown, `span` how many.

var cut := 0
var span := 0
var row_min := 0
var row_max := -1
var count := 0
var width := 0


## `vis` is one value a hex, 0 unexplored; without fog every hex is known.
static func of(vis: PackedFloat32Array, grid_width: int, grid_height: int, wraps: bool,
		fog: bool) -> KnownLand:
	var known := KnownLand.new()
	known.width = grid_width
	var columns := PackedByteArray()
	columns.resize(grid_width)
	var low := grid_height
	var high := -1
	for row in grid_height:
		for col in grid_width:
			var index := row * grid_width + col
			if fog and (index >= vis.size() or vis[index] <= 0.0):
				continue
			known.count += 1
			columns[col] = 1
			low = mini(low, row)
			high = maxi(high, row)
	if known.count == 0:
		return known
	known.row_min = low
	known.row_max = high
	var first := columns.find(1)
	var last := columns.rfind(1)
	if not wraps:
		known.cut = first
		known.span = last - first + 1
		return known
	# The widest empty run, walked once round from a known column so a run over the seam is one run.
	var widest := 0
	var after_widest := first
	var run := 0
	for step in range(1, grid_width + 1):
		var col := (first + step) % grid_width
		if columns[col] == 0:
			run += 1
		else:
			if run > widest:
				widest = run
				after_widest = col
			run = 0
	known.cut = after_widest if widest > 0 else 0
	known.span = grid_width - widest
	return known


func is_empty() -> bool:
	return count == 0


func rows() -> int:
	return row_max - row_min + 1


## How far right of the cut `col` stands, `0 ..< width`.
func shifted(col: int) -> int:
	return posmod(col - cut, width)


func holds(col: int, row: int) -> bool:
	return count > 0 and row >= row_min and row <= row_max and shifted(col) < span


## The box of the known hexes in hex radii (pointy-top, odd rows half a hex right).
func unit_size() -> Vector2:
	if count == 0:
		return Vector2.ZERO
	return Vector2((float(span) + 0.5) * MapView.SQRT3, 1.5 * float(rows() - 1) + 2.0)


## Hex centre inside that box, in hex radii from its top left.
func unit_center(col: int, row: int) -> Vector2:
	var x := MapView.SQRT3 * (float(shifted(col)) + 0.5 * float(row & 1) + 0.5)
	return Vector2(x, 1.5 * float(row - row_min) + 1.0)


## The hex under a point of that box, `Vector2i(-1, -1)` outside the known columns and rows.
func hex_at(unit: Vector2) -> Vector2i:
	if count == 0:
		return Vector2i(-1, -1)
	var best := Vector2i(-1, -1)
	var nearest := INF
	var guess := roundi((unit.y - 1.0) / 1.5) + row_min
	for row in [guess - 1, guess, guess + 1]:
		if row < row_min or row > row_max:
			continue
		var across := roundi(unit.x / MapView.SQRT3 - 0.5 - 0.5 * float(row & 1))
		var col := posmod(cut + clampi(across, 0, span - 1), width)
		var distance := unit.distance_squared_to(unit_center(col, row))
		if distance < nearest:
			nearest = distance
			best = Vector2i(col, row)
	return best
