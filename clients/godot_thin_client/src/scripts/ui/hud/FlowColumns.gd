class_name FlowColumns
extends Container

## **ONE ZONE'S CONTENT, FLOWED COLUMN-MAJOR INTO FIXED-WIDTH COLUMNS AT THE STRIP HEIGHT** - the Band/City dock's bottom
## shell. Each child is one BLOCK (a head, a row, a box row, a chart); the container gives every block the column width,
## reads its minimum height AT that width, and fills a column down to `strip_height` before starting the next. The
## container's width is therefore content-dependent (`columns x column_width` + gaps), which is the rule - the page
## scrolls along its long axis - while its height is the strip's, which is fixed, so the reservation cannot move.
##
## A child carrying the `KEEP_META` meta is never left at the foot of a column without the child that follows it (a head
## stays with its first row); a run of keep-marked children moves as one. A block taller than the strip starts a column of
## its own and overflows it - nothing here clips and nothing scrolls, so such a block is a defect to split.
##
## **THE WRAPPED-LABEL QUIRK.** An autowrapping `Label`'s minimum height is a function of its CURRENT width, so a block
## read before it has been given the column width answers for some other width. Every sort therefore gives each block the
## column width FIRST (`fit_child_in_rect` with the block's last-read height), and the block's `minimum_size_changed`
## re-queues the sort (a `Container` already listens to its children), so a wrapped block settles in the following
## frame rather than being measured once at the wrong width.

const KEEP_META := "flow_keep_with_next"
## A child carrying this sits flush under the child before it (no `block_separation`), so the pieces of one bordered box
## read as one box where it runs down a column.
const TIGHT_META := "flow_tight_with_previous"

## The width of one column, set by whoever hosts this container (the panel reads it off the zone's declared width).
var column_width: float = 0.0:
	set(value):
		if not is_equal_approx(column_width, value):
			column_width = value
			update_minimum_size()
			queue_sort()
## The height a column fills before the next starts: the strip's body, less its own scrollbar.
var strip_height: float = 0.0:
	set(value):
		if not is_equal_approx(strip_height, value):
			strip_height = value
			update_minimum_size()
			queue_sort()
## Gap between two blocks in a column.
var block_separation: float = 0.0:
	set(value):
		block_separation = value
		update_minimum_size()
		queue_sort()
## Gap between two columns.
var column_separation: float = 0.0:
	set(value):
		column_separation = value
		update_minimum_size()
		queue_sort()

## Mark `block` keep-with-next.
static func keep_with_next(block: Control) -> void:
	block.set_meta(KEEP_META, true)

## Mark `block` flush under its predecessor.
static func tight_with_previous(block: Control) -> void:
	block.set_meta(TIGHT_META, true)

func _gap_before(block: Control) -> float:
	return 0.0 if bool(block.get_meta(TIGHT_META, false)) else block_separation

func _blocks() -> Array[Control]:
	var out: Array[Control] = []
	for child in get_children():
		if child is Control and (child as Control).visible and not (child as Control).top_level:
			out.append(child as Control)
	return out

## `[{block, column, y, height}]` for every block, and the number of columns, as the greedy fill places them.
func plan() -> Dictionary:
	var blocks := _blocks()
	var placed: Array[Dictionary] = []
	var column := 0
	var y := 0.0
	var index := 0
	while index < blocks.size():
		# A run of keep-with-next blocks plus the one that ends it moves as one unit.
		var end := index
		var run_height := _height_of(blocks[index])
		while end + 1 < blocks.size() and bool(blocks[end].get_meta(KEEP_META, false)):
			end += 1
			run_height += _gap_before(blocks[end]) + _height_of(blocks[end])
		var lead := 0.0 if y <= 0.0 else _gap_before(blocks[index])
		if y > 0.0 and strip_height > 0.0 and y + lead + run_height > strip_height:
			column += 1
			y = 0.0
			lead = 0.0
		for i in range(index, end + 1):
			var h := _height_of(blocks[i])
			if y > 0.0:
				y += _gap_before(blocks[i])
			placed.append({"block": blocks[i], "column": column, "y": y, "height": h})
			y += h
		index = end + 1
	return {"placed": placed, "columns": column + 1 if not blocks.is_empty() else 0}

func _height_of(block: Control) -> float:
	return block.get_combined_minimum_size().y

func _get_minimum_size() -> Vector2:
	var columns: int = int(plan()["columns"])
	if columns <= 0:
		return Vector2.ZERO
	return Vector2(float(columns) * column_width + float(columns - 1) * column_separation, 0.0)

func _notification(what: int) -> void:
	if what != NOTIFICATION_SORT_CHILDREN:
		return
	for entry in plan()["placed"]:
		var x := float(entry["column"]) * (column_width + column_separation)
		fit_child_in_rect(entry["block"], Rect2(x, float(entry["y"]), column_width, float(entry["height"])))

## The tallest block's minimum height, for a harness asserting that no block overflows the strip.
func tallest_block() -> float:
	var tallest := 0.0
	for block in _blocks():
		tallest = maxf(tallest, _height_of(block))
	return tallest
