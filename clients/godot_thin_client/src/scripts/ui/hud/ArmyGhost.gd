class_name ArmyGhost
extends Control

## **THE "+ NEW <SIZE>" SLOT** among the SELECTED unit's children on the org chart: a dashed box the size of a unit's
## box. Enabled it reads `+ New Platoon`; greyed it reads `+ New Squad` over `Learn the Hundred first · 3 battles`
## (a guard still at Squad size cannot hold Squads until the next size is learned). Takes no input -- the chart
## hit-tests it, and its tooltip rides the chart's. Pure view of `ArmyReport.ghost_for`'s answer.

var _enabled: bool = false

static func make(spec: Dictionary, size: Vector2) -> ArmyGhost:
	var ghost := ArmyGhost.new()
	ghost.name = HudArmyVocab.CHART_GHOST_NAME
	ghost.custom_minimum_size = size
	ghost.size = size
	ghost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ghost._enabled = bool(spec.get("enabled", false))
	var column := VBoxContainer.new()
	column.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override("separation", HudArmyVocab.BOX_ROW_GAP)
	ghost.add_child(column)
	var title := Label.new()
	title.name = "GhostLabel"
	title.text = String(spec.get("label", ""))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title.add_theme_font_size_override("font_size", HudArmyVocab.GHOST_FONT_SIZE)
	title.add_theme_color_override("font_color", HudStyle.INK if ghost._enabled else HudStyle.INK_FAINT)
	column.add_child(title)
	var reason_text := String(spec.get("reason", ""))
	if reason_text != "":
		var reason := Label.new()
		reason.name = "GhostReason"
		reason.text = reason_text
		reason.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		reason.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		reason.mouse_filter = Control.MOUSE_FILTER_IGNORE
		reason.add_theme_font_size_override("font_size", HudArmyVocab.GHOST_REASON_FONT_SIZE)
		reason.add_theme_color_override("font_color", HudStyle.INK_FAINT)
		column.add_child(reason)
	return ghost

func is_enabled() -> bool:
	return _enabled

func _draw() -> void:
	var ink := HudStyle.INK_DIM if _enabled else HudStyle.LINE
	var inset := HudArmyVocab.GHOST_BORDER * 0.5
	var rect := Rect2(Vector2(inset, inset), size - Vector2(inset, inset) * 2.0)
	var corners := [rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y)]
	for index in range(corners.size()):
		draw_dashed_line(corners[index], corners[(index + 1) % corners.size()], ink, HudArmyVocab.GHOST_BORDER,
			HudArmyVocab.GHOST_DASH)
