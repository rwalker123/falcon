class_name ProductionGrip
extends Control

## **THE DRAG GRIP** at the far left of a draggable bench row: two columns of three dots. Dim at rest and
## brighter while the pointer is over the row (`set_lit`). It takes the drag cursor, and passes every press on to
## the row beneath it, so pressing the grip still starts a drag or a click like any other part of the row.

var _lit := false

func _init() -> void:
	custom_minimum_size = Vector2(HudProductionVocab.ROW_GRIP_WIDTH, 0.0)
	mouse_filter = Control.MOUSE_FILTER_PASS
	mouse_default_cursor_shape = Control.CURSOR_DRAG
	tooltip_text = HudProductionVocab.GRIP_TOOLTIP
	size_flags_vertical = Control.SIZE_FILL

func set_lit(lit: bool) -> void:
	_lit = lit
	queue_redraw()

func _draw() -> void:
	var ink: Color = HudStyle.INK if _lit else HudStyle.INK_FAINT
	var columns := HudProductionVocab.GRIP_COLUMNS
	var rows := HudProductionVocab.GRIP_ROWS
	var width := float(columns - 1) * HudProductionVocab.GRIP_DOT_COLUMN_GAP
	var height := float(rows - 1) * HudProductionVocab.GRIP_DOT_ROW_GAP
	var origin := (size - Vector2(width, height)) * 0.5
	for column in range(columns):
		for row in range(rows):
			draw_circle(origin + Vector2(float(column) * HudProductionVocab.GRIP_DOT_COLUMN_GAP,
				float(row) * HudProductionVocab.GRIP_DOT_ROW_GAP), HudProductionVocab.GRIP_DOT_RADIUS, ink)
