class_name ProductionColumns
extends RefCounted

## **TWO COLUMNS, SIDE BY SIDE, EACH TOP ALIGNED** — what a detail view builds once its panel is at least
## wide enough for two (the place view, when it has both sides). The views hand over the controls of each column; narrower, they add
## the same controls to themselves in one stack, so every control exists in both shapes.

## Add a row holding `left` and `right` (arrays of controls) to `parent`: the left takes the room, the right is
## `right_width` wide (a status column needs no more than that).
static func add_two_up(parent: Container, left: Array, right: Array, right_width: float) -> void:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", HudProductionVocab.COLUMN_SEPARATION)
	row.add_child(_column(left))
	var right_column := _column(right)
	right_column.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	right_column.custom_minimum_size.x = right_width
	row.add_child(right_column)
	parent.add_child(row)

static func _column(controls: Array) -> VBoxContainer:
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	column.size_flags_stretch_ratio = 1.0
	column.add_theme_constant_override("separation", HudProductionVocab.SECTION_SEPARATION)
	for control in controls:
		column.add_child(control)
	return column
