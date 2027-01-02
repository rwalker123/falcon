class_name OverlayKey
extends VBoxContainer

## **An overlay's colour key**, drawn from the legend the map publishes: the five steps as a ramp,
## the keys off it, and the rows of an overlay that has no steps. Long keys are paged.

const KEY_ROWS_PER_PAGE := 4
const COLUMNS := 2
const SWATCH := 16.0
const STEP_SIZE := Vector2(18, 14)
## The small map's ramp stands beside `−` and `+`.
const SMALL_STEP_SIZE := Vector2(9, 14)
const GAP := 7
const COLUMN_GAP := 18
## The view's ramp: wide enough for a figure at each end and one in the middle.
const WIDE_STEP_SIZE := Vector2(48, 14)

## The width the key has to stand in; two columns of long words that overrun it become one.
var room := INF
var _page := 0
var _legend: Dictionary = {}


func show_legend(legend: Dictionary) -> void:
	if String(legend.get("key", "")) != String(_legend.get("key", "")):
		_page = 0
	_legend = legend
	_rebuild()


func _rebuild() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	add_theme_constant_override("separation", 2)
	if not (_legend.get("ramp", []) as Array).is_empty():
		add_child(_figured_ramp())
	var entries: Array = _legend.get("keys", []) if _legend.has("ramp") else _legend.get("rows", [])
	var columns := COLUMNS if _widest(entries) * COLUMNS + COLUMN_GAP <= room else 1
	var per_page := columns * KEY_ROWS_PER_PAGE
	var pages := maxi(1, ceili(float(entries.size()) / per_page))
	_page = clampi(_page, 0, pages - 1)
	var grid := GridContainer.new()
	grid.columns = columns
	grid.add_theme_constant_override("h_separation", COLUMN_GAP)
	grid.add_theme_constant_override("v_separation", 0)
	for entry: Dictionary in entries.slice(_page * per_page, (_page + 1) * per_page):
		grid.add_child(_entry(entry))
	add_child(grid)
	for line: Dictionary in _legend.get("facts", []):
		var label := LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET, String(line.get("text", "")))
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		add_child(label)
	if pages > 1:
		var pager := LookStyle.pick(LookStyle.NOTE_SIZE)
		pager.name = "KeyPages"
		pager.set_pick(HudLandPanelVocab.PAGE_OF % [_page + 1, pages], true, false)
		pager.stepped.connect(func(by: int) -> void:
			_page = posmod(_page + by, pages)
			_rebuild())
		add_child(pager)
	tooltip_text = String(_legend.get("description", ""))


func _widest(entries: Array) -> float:
	var out := 0.0
	for entry: Dictionary in entries:
		var row := _entry(entry)
		add_child(row)
		out = maxf(out, row.get_combined_minimum_size().x)
		remove_child(row)
		row.queue_free()
	return out


## The colours with the words of a channel whose figures mean little alone at their ends, and under
## them the low, middle and high figures.
func _figured_ramp() -> VBoxContainer:
	var block := VBoxContainer.new()
	block.add_theme_constant_override("separation", 0)
	var ends: Array = _legend.get("ends", [])
	var row := ramp_row({"ramp": _legend["ramp"], "ranges": _legend.get("ranges", []),
		"description": _legend.get("description", ""),
		"lo": ends[0] if not ends.is_empty() else "", "hi": ends[1] if not ends.is_empty() else ""},
		WIDE_STEP_SIZE)
	block.add_child(row)
	var figures: Array = _legend.get("figures", [])
	var line := HBoxContainer.new()
	line.name = "Figures"
	# As wide as the colours, and standing under them.
	var lead := Control.new()
	var before := row.get_child(0) as Label
	lead.custom_minimum_size.x = before.get_combined_minimum_size().x + GAP if before.text != "" else 0.0
	line.add_child(lead)
	var under := HBoxContainer.new()
	under.custom_minimum_size.x = WIDE_STEP_SIZE.x * (_legend["ramp"] as Array).size()
	for index in figures.size():
		var words := String(figures[index])
		if index == figures.size() - 1:
			words = "%s %s" % [words, _legend.get("unit", "")]
		var label := LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET, words)
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		if figures.size() > 1 and index == 0:
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		elif figures.size() > 1 and index == figures.size() - 1:
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		under.add_child(label)
	line.add_child(under)
	block.add_child(line)
	return block


## Low word, the colours, high word. Each colour says its range on hover.
static func ramp_row(legend: Dictionary, step_size: Vector2 = STEP_SIZE) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", GAP)
	row.tooltip_text = String(legend.get("description", ""))
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET, String(legend.get("lo", ""))))
	var ramp := HBoxContainer.new()
	ramp.add_theme_constant_override("separation", 0)
	ramp.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var ranges: Array = legend.get("ranges", [])
	var colors: Array = legend.get("ramp", [])
	for index in colors.size():
		var step := ColorRect.new()
		step.color = colors[index]
		step.tooltip_text = String(ranges[index]) if index < ranges.size() else ""
		step.custom_minimum_size = step_size
		step.mouse_filter = Control.MOUSE_FILTER_PASS
		ramp.add_child(step)
	row.add_child(ramp)
	row.add_child(LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET, String(legend.get("hi", ""))))
	return row


func _entry(entry: Dictionary) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", GAP)
	row.add_child(swatch(entry))
	var words := String(entry.get("label", ""))
	var value := String(entry.get("value_text", ""))
	if value != "":
		words = "%s %s" % [words, value]
	row.add_child(LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET, words))
	row.tooltip_text = String(entry.get("tip", ""))
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	return row


static func swatch(entry: Dictionary) -> Control:
	var box := Swatch.new()
	box.entry = entry
	box.custom_minimum_size = Vector2(SWATCH, SWATCH)
	box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	box.mouse_filter = Control.MOUSE_FILTER_PASS
	return box


class Swatch:
	extends Control

	const HATCH_STEP := 6.0
	const HATCH_WIDTH := 3.0
	const EDGE_WIDTH := 1.5

	var entry: Dictionary = {}

	func _draw() -> void:
		var box := Rect2(Vector2.ZERO, size)
		var texture := entry.get("texture", null) as Texture2D
		if texture != null:
			draw_texture_rect(texture, box, false)
			return
		draw_rect(box, entry.get("color", Color.TRANSPARENT))
		if String(entry.get("swatch_kind", "")) != OverlayLegend.SWATCH_KIND_HATCHED:
			return
		# The map pass's own ink, angle and contour, handed over by the row.
		var ink: Color = entry.get("hatch_color", Color.WHITE)
		var along: Vector2 = (entry.get("hatch_direction", Vector2.ONE) as Vector2).normalized()
		var across := along.orthogonal()
		var reach := size.length() * 0.5
		var at := -reach
		while at <= reach:
			var middle := size * 0.5 + across * at
			var line := Geometry2D.intersect_polyline_with_polygon(
				PackedVector2Array([middle - along * reach, middle + along * reach]),
				PackedVector2Array([Vector2.ZERO, Vector2(size.x, 0.0), size, Vector2(0.0, size.y)]))
			for piece: PackedVector2Array in line:
				draw_polyline(piece, ink, HATCH_WIDTH)
			at += HATCH_STEP
		if entry.has("edge_color"):
			draw_rect(box, entry["edge_color"], false, EDGE_WIDTH)
