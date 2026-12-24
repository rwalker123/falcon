class_name ProductionColumns
extends RefCounted

## **TWO COLUMNS, SIDE BY SIDE, EACH TOP ALIGNED** — what a detail view builds once its panel is at least
## wide enough for two (the place view, when it has both sides). The views hand over the controls of each column; narrower, they add
## the same controls to themselves in one stack, so every control exists in both shapes.

## Add a row holding `left` and `right` (arrays of controls) to `parent`, equal widths.
static func add_two_up(parent: Container, left: Array, right: Array) -> void:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", HudProductionVocab.COLUMN_SEPARATION)
	row.add_child(_column(left))
	row.add_child(_column(right))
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
